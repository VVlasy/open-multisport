import Foundation
import Shared
import UIKit
import WatchConnectivity

/// Phone side of the phone-to-watch link.
///
/// Everything here has to work with no UI on screen. iOS launches the app in
/// the background to deliver a WatchConnectivity payload, and in that launch
/// SwiftUI never builds a scene - so the session is activated from the app
/// delegate (see `AppDelegate`), and a snapshot the watch asks for is loaded
/// from `CoreEnvironment.client` rather than from a view model that does not
/// exist yet.
///
/// Which transport does what, and what each one needs:
///   - `updateApplicationContext` - one latest snapshot, replacing whatever was
///     there. Delivered whenever the watch next comes up; neither app has to be
///     frontmost. This is the normal sync path.
///   - `transferUserInfo` - queued and guaranteed, in order. Used for transfer
///     and revoke, which must not be coalesced away, and as the fallback for a
///     context that would not take.
///   - `sendMessage` - only while the counterpart is reachable, which for the
///     phone means the watch app is frontmost. Never the only path to anything.
final class PhoneConnectivity: NSObject, ObservableObject {

    static let shared = PhoneConnectivity()

    /// False until WCSession finishes activating.
    ///
    /// Every flag below starts false, so before activation "no watch paired"
    /// and "watch paired" are indistinguishable - and the settings screen used
    /// that window to tell someone wearing an Apple Watch that they had none.
    /// Nothing may draw a conclusion from those flags until this is true.
    @Published private(set) var hasActivatedSession = false

    @Published private(set) var isWatchPaired = false
    @Published private(set) var isWatchAppInstalled = false

    /// A live link *right now*. On iOS this is true only while the watch app is
    /// frontmost, so it goes false a few seconds after the wrist drops. Use it
    /// for `sendMessage` and nothing else - it is not "is the watch there".
    @Published private(set) var isWatchReachable = false

    /// When the watch last actually spoke to us, from the stored custody state.
    @Published private(set) var lastWatchContactAt: Date?

    /// The last watch to identify itself, so a transfer can be pinned to it.
    @Published private(set) var lastWatchDeviceId: String?

    /// True while a reclaim is queued but not yet delivered to the watch.
    /// `transferUserInfo` is guaranteed but not immediate - it lands when the
    /// watch next wakes - so this is what lets the UI wait for it honestly
    /// rather than claiming the card is back the instant the button is pressed.
    @Published private(set) var isReclaimPending = false
    private var pendingReclaim: WCSessionUserInfoTransfer?

    /// The same, for the hand-off in the other direction. Custody only moves to
    /// the watch once this clears: flipping on send would stop the phone
    /// showing the code while the watch might never have received it, leaving
    /// the card on neither device.
    @Published private(set) var isTransferPending = false
    private var pendingTransfer: WCSessionUserInfoTransfer?
    private var pendingTransferDeviceId: String?

    @Published private(set) var lastSyncedAt: Date?

    // There is deliberately no "is the watch nearby" here any more. The phone
    // cannot answer that: `isWatchReachable` only means the watch app is
    // frontmost, and the check-in that would have stood in for it arrives only
    // when someone opens the watch app - watchOS will not schedule a reliable
    // background one. Custody decides what the phone shows instead. See
    // docs/WATCH.md, "Why the phone does not mirror the code".

    /// Guards the state below: WatchConnectivity delivers on a background queue
    /// while the UI sets these from the main one.
    private let lock = NSLock()
    private var storedSnapshotProvider: (() async -> CardSnapshot?)?
    private var storedOnWatchContact: (() -> Void)?

    /// Held when a push is attempted before activation has finished, and
    /// flushed the moment it does. Without it the first snapshot after launch -
    /// the one that comes back from cache almost immediately, before the
    /// session is ready - was silently dropped and never retried.
    private var pendingSnapshot: CardSnapshot?
    private var isFetchingPhoto = false

    /// Set by the UI so that a refresh the watch asks for also updates what the
    /// user is looking at. Absent in a background launch, where
    /// `loadSnapshot(forceRefresh:)` falls back to the shared client.
    var snapshotProvider: (() async -> CardSnapshot?)? {
        get { lock.withLock { storedSnapshotProvider } }
        set { lock.withLock { storedSnapshotProvider = newValue } }
    }

    /// Set by the app so transfer state can be updated on contact.
    var onWatchContact: (() -> Void)? {
        get { lock.withLock { storedOnWatchContact } }
        set { lock.withLock { storedOnWatchContact = newValue } }
    }

    private var session: WCSession?
    private var didRequestActivation = false

    /// Safe to call more than once; only the first call activates.
    func activate() {
        guard WCSession.isSupported(), !didRequestActivation else { return }
        didRequestActivation = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session
    }

    /// Pushes the snapshot to the watch (regular sync, no transfer).
    func send(_ snapshot: CardSnapshot) {
        guard let session else { return }
        guard session.activationState == .activated else {
            lock.withLock { pendingSnapshot = snapshot }
            return
        }
        guard session.isPaired else { return }
        push(snapshot, on: session)
    }

    /// Transfers the card to the watch with credentials for independent auth.
    func sendTransfer(snapshot: CardSnapshot, credentialsJson: String) {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        let payload = WatchSync.shared.encodeTransfer(
            snapshot: snapshot,
            credentialsJson: credentialsJson,
            region: CoreEnvironment.region ?? "cz",
            custodyAtMillis: Self.freshCustodyStamp
        )
        // Guaranteed delivery: a transfer command must survive the watch being
        // out of range, and must not be replaced by a later plain sync.
        let transfer = session.transferUserInfo(payload as [String: Any])
        lock.withLock {
            pendingTransfer = transfer
            pendingTransferDeviceId = lastWatchDeviceId
        }
        // Set synchronously: this is only called from the UI, and the sheet
        // reads it on the very next render - an async hop would show one frame
        // of "done" before the wait had visibly begun.
        isTransferPending = true
        markSynced()
    }

    /// Gives the watch something to receive, so its delivery proves it is there.
    ///
    /// While the card is on the watch the phone sends it no snapshots, so
    /// without this there would be nothing in flight to confirm and the
    /// 48-hour window would rest entirely on someone opening the watch app.
    func pingWatch() {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        guard CoreEnvironment.client.cardLocation == .watch else { return }
        let alreadyQueued = session.outstandingUserInfoTransfers.contains {
            $0.userInfo[WatchRequest.key] as? String == WatchRequest.ping
        }
        guard !alreadyQueued else { return }
        session.transferUserInfo(WatchRequest.payload(WatchRequest.ping))
    }

    /// The stamp to put on a custody *instruction*.
    ///
    /// Deliberately `now` rather than the stored custody time. Two of these
    /// commands are sent before the local write (a transfer waits for the watch
    /// to confirm; a revoke to a foreign watch never writes at all), so the
    /// stored value still describes the previous change - the one the watch has
    /// already applied - and the instruction would fail its `newer than what I
    /// have` test and vanish.
    ///
    /// Plain snapshot syncs do the opposite and send the *stored* stamp, which
    /// is what lets a retained application context lose to a hand-off that
    /// happened after it was written. Instructions are news; syncs are state.
    private static var freshCustodyStamp: Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    /// Tells the watch the card has come back to the phone. The watch keeps it
    /// and goes back to being a mirror; see `WatchSync.encodeReclaim`.
    func sendReclaim() {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        let transfer = session.transferUserInfo(WatchSync.shared.encodeReclaim(custodyAtMillis: Self.freshCustodyStamp) as [String: Any])
        lock.withLock { pendingReclaim = transfer }
        isReclaimPending = true // synchronous for the same reason as the transfer
    }

    /// Tells the watch the card has been revoked.
    func sendRevoke() {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        session.transferUserInfo(WatchSync.shared.encodeRevoke(custodyAtMillis: Self.freshCustodyStamp) as [String: Any])
    }

    /// Loads a snapshot with no UI involved.
    ///
    /// When the app is on screen this goes through the view model, so the
    /// screen updates too. In a background launch there is no view model and it
    /// goes straight to the shared client. Either way the watch gets an answer.
    func loadSnapshot(forceRefresh: Bool) async -> CardSnapshot? {
        if let snapshotProvider {
            return await snapshotProvider()
        }
        let client = CoreEnvironment.client
        guard client.isSignedIn else { return client.cachedSnapshot() }
        let result: SnapshotResult?
        if forceRefresh {
            result = try? await client.reloadSnapshot()
        } else {
            result = try? await client.loadSnapshot(maxAgeMillis: 5 * 60 * 1000)
        }
        // A stale card beats no card: the watch can still derive a code from it.
        return result?.snapshot ?? client.cachedSnapshot()
    }

    /// The whole background round trip: the watch asked, we load, we push.
    func serveSnapshotRequest() {
        Task { [weak self] in
            guard let self, let snapshot = await self.loadSnapshot(forceRefresh: true) else { return }
            self.reconcile(snapshot)
        }
    }

    /// What every fresh snapshot goes through, from whichever path produced it.
    ///
    /// The device-binding check comes first, and it is not a refresh problem.
    /// The phone and the watch share one virtual-access registration, so when
    /// the card is activated on another device they are both the old device -
    /// and the right answer for both is to stop, not to sync harder.
    /// - Returns: false when the snapshot must not reach the wrist at all, so a
    ///   caller holding one can refuse rather than merely follow this with a
    ///   check that has already been overtaken.
    @discardableResult
    func reconcile(_ snapshot: CardSnapshot) -> Bool {
        let client = CoreEnvironment.client
        let change = client.reconcileDeviceBinding(snapshot: snapshot)
        // Superseded, or never set up on this device at all: either way there is
        // no code to put on the wrist, and a blank one is worse than none.
        if change == .superseded || client.cardNeedsSetup(snapshot: snapshot) {
            print("[watch-sync] no virtual access on this device; retiring this phone and watch")
            client.revokeFromWatch()
            sendRevoke()
            return false
        }
        guard client.cardLocation == .phone else { return false }
        send(snapshot)
        return true
    }

    private func push(_ snapshot: CardSnapshot, on session: WCSession) {
        let client = CoreEnvironment.client
        var payload: [String: Any] = [
            WatchSync.shared.VERSION_KEY: WatchSync.shared.PROTOCOL_VERSION,
            WatchSync.shared.SNAPSHOT_KEY: SnapshotCodec.shared.encode(snapshot: snapshot),
            // Says outright where the card is, rather than leaving the watch to
            // infer it from what this payload happens to contain. Stamped, so a
            // context set before a hand-off cannot undo it by arriving late.
            WatchSync.shared.CUSTODY_KEY: client.cardLocation.name,
            WatchSync.shared.CUSTODY_AT_KEY: client.custodyChangedAtMillis,
        ]
        if let avatar = avatarData(for: snapshot) {
            payload[WatchAvatar.key] = avatar
        }
        if let art = cardArtData(for: snapshot) {
            payload[WatchCardArt.key] = art
        }
        do {
            try session.updateApplicationContext(payload)
            markSynced()
        } catch {
            // A context that will not take is worth one queued retry - user info
            // is delivered even if the watch is nowhere near right now.
            print("[watch-sync] updateApplicationContext failed: \(error); queueing instead")
            session.transferUserInfo(payload)
            markSynced()
        }
    }

    /// The photo to put on the wrist: the locally chosen avatar if there is one,
    /// otherwise a cached copy of the card's own photo.
    ///
    /// The download happens once and off the sync path - this call never blocks
    /// on the network - and the push that follows it carries the result.
    private func avatarData(for snapshot: CardSnapshot) -> Data? {
        let account = snapshot.member?.id ?? snapshot.card.id
        if let local = AvatarStore.load(for: CoreEnvironment.client.providerId, account: account),
           let encoded = WatchAvatar.encode(local) {
            return encoded
        }
        guard let urlString = snapshot.card.photoUrl, let url = URL(string: urlString) else {
            return nil
        }
        // Deliberately the same cache the card screen fills. Fetching the photo
        // separately meant a second request that could fail on its own - an
        // expiring URL, a token the plain session does not carry - and leave the
        // watch with no photo while the phone was happily showing one. If the
        // phone can draw it, the watch gets exactly those bytes.
        if let shown = RemoteImageCache.load(for: url) {
            return WatchAvatar.encode(shown)
        }
        fetchPhoto(from: url, then: snapshot)
        return nil
    }

    /// Same sourcing rule as the photo: whatever the card screen has already
    /// fetched and cached is what the watch gets.
    private func cardArtData(for snapshot: CardSnapshot) -> Data? {
        guard let urlString = snapshot.card.imageUrl, let url = URL(string: urlString) else {
            return nil
        }
        if let shown = RemoteImageCache.load(for: url) {
            return WatchAvatar.encode(shown)
        }
        fetchPhoto(from: url, then: snapshot)
        return nil
    }

    private func fetchPhoto(from url: URL, then snapshot: CardSnapshot) {
        let shouldStart = lock.withLock { () -> Bool in
            guard !isFetchingPhoto else { return false }
            isFetchingPhoto = true
            return true
        }
        guard shouldStart else { return }

        Task { [weak self] in
            defer { self?.lock.withLock { self?.isFetchingPhoto = false } }
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { return }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return }
            guard UIImage(data: data) != nil else { return }
            RemoteImageCache.save(data, for: url)
            // Now that there is a photo to send, send it.
            self?.send(snapshot)
        }
    }

    private func markSynced() {
        DispatchQueue.main.async { self.lastSyncedAt = Date() }
    }

    /// Vets an inbound payload and records the contact. False means ignore it.
    ///
    /// An iPhone can be paired with several Apple Watches, and WatchConnectivity
    /// talks to whichever is active without saying which. So the holder is
    /// pinned at transfer time and any *other* watch that speaks up while the
    /// card is out gets its copy revoked rather than served - otherwise
    /// switching watches would hand the card over silently and leave two of them
    /// believing they hold it.
    @discardableResult
    private func admit(_ payload: [String: Any]) -> Bool {
        let client = CoreEnvironment.client
        let deviceId = WatchRequest.deviceId(payload)

        if let deviceId, client.isForeignWatch(deviceId: deviceId) {
            print("[watch-sync] a second Apple Watch spoke up; revoking its copy")
            sendRevoke()
            return false
        }
        if let deviceId {
            client.recordWatchDeviceId(deviceId: deviceId)
            DispatchQueue.main.async { self.lastWatchDeviceId = deviceId }
        }
        noteContact()
        return true
    }

    /// Records that the watch spoke to us.
    ///
    /// It goes straight to the shared client rather than through the UI
    /// callback, because a background launch has no UI to install one - and
    /// that is exactly the launch a queued check-in arrives in.
    private func noteContact() {
        CoreEnvironment.client.recordWatchContact()
        let callback = onWatchContact
        DispatchQueue.main.async {
            callback?()
            self.refreshContactState()
        }
    }

    private func refreshContactState() {
        let millis = CoreEnvironment.client.readTransferState().lastWatchContactMillis?.int64Value
        lastWatchContactAt = millis.map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
}

extension PhoneConnectivity: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error {
            print("[watch-sync] activation failed: \(error)")
        }
        DispatchQueue.main.async {
            self.hasActivatedSession = state == .activated
            self.isWatchPaired = session.isPaired
            self.isWatchAppInstalled = session.isWatchAppInstalled
            self.isWatchReachable = session.isReachable
            self.refreshContactState()
        }
        let pending = lock.withLock { () -> CardSnapshot? in
            defer { pendingSnapshot = nil }
            return pendingSnapshot
        }
        if let pending, state == .activated, session.isPaired {
            push(pending, on: session)
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Switching to a different paired watch: re-activate for the new one.
        WCSession.default.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isWatchPaired = session.isPaired
            self.isWatchAppInstalled = session.isWatchAppInstalled
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isWatchReachable = session.isReachable
            if session.isReachable {
                self.onWatchContact?()
            }
        }
    }

    /// The watch asking for a fresh snapshot while both apps are awake.
    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        guard admit(message) else {
            replyHandler([:])
            return
        }
        guard WatchRequest.isSnapshotRequest(message) else {
            replyHandler([:])
            return
        }
        Task { [weak self] in
            guard let self, let snapshot = await self.loadSnapshot(forceRefresh: true) else {
                replyHandler([:])
                return
            }
            // The binding check comes first, not after: answering and then
            // revoking hands the watch a code it was never entitled to and
            // relies on a second message to take it back. `reconcile` also
            // leaves a servable snapshot in the application context, so a watch
            // that cold starts later finds it without having to ask again.
            guard self.reconcile(snapshot) else {
                replyHandler([:])
                return
            }
            replyHandler([
                WatchSync.shared.VERSION_KEY: WatchSync.shared.PROTOCOL_VERSION,
                WatchSync.shared.SNAPSHOT_KEY: SnapshotCodec.shared.encode(snapshot: snapshot),
            ])
        }
    }

    /// The same request with no reply expected.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard admit(message) else { return }
        if WatchRequest.isSnapshotRequest(message) {
            serveSnapshotRequest()
        }
    }

    /// The background-capable half of the same request. The watch queues this
    /// when the phone is not reachable; iOS launches us to deliver it, and the
    /// answer goes back as an application context the watch picks up on its own
    /// next wake. That round trip needs neither app to be on screen.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard admit(userInfo) else { return }
        if WatchRequest.isSnapshotRequest(userInfo) {
            serveSnapshotRequest()
        }
    }

    /// A queued transfer reaching the watch is contact evidence in its own
    /// right, and the only kind that needs nobody to open anything. watchOS
    /// wakes the watch app to receive it, so this fires while the wearer is
    /// doing nothing at all - which is what keeps the 48-hour window honest.
    func session(
        _ session: WCSession,
        didFinish userInfoTransfer: WCSessionUserInfoTransfer,
        error: Error?
    ) {
        guard error == nil else { return }
        noteContact()

        let wasReclaim = lock.withLock { () -> Bool in
            guard pendingReclaim === userInfoTransfer else { return false }
            pendingReclaim = nil
            return true
        }
        if wasReclaim {
            DispatchQueue.main.async { self.isReclaimPending = false }
        }

        let deviceId = lock.withLock { () -> String?? in
            guard pendingTransfer === userInfoTransfer else { return .none }
            pendingTransfer = nil
            let id = pendingTransferDeviceId
            pendingTransferDeviceId = nil
            return .some(id)
        }
        if case .some(let watchDeviceId) = deviceId {
            // The watch has it. Only now does the phone let go.
            CoreEnvironment.client.transferToWatch(watchDeviceId: watchDeviceId)
            DispatchQueue.main.async { self.isTransferPending = false }
        }
    }
}
