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

    /// True while custody is back on the phone but the id is still on the
    /// watch - the half of a reclaim the sheet has to wait for before the
    /// code can be drawn here. Mirrors `client.isAwaitingInstallationReturn`,
    /// published so the UI re-renders the moment the watch answers.
    @Published private(set) var isReturnPending = false

    /// Set by the UI so the screen redraws the code the moment the id is
    /// back. Absent in a background launch, where the next launch reads the
    /// restored card from the cache anyway.
    var onInstallationReturned: (() -> Void)?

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

    /// Whether the current signed-out spell has already been announced to the
    /// watch. See `serveSnapshotRequest`.
    private var signOutAnnounced = false
    private var didRequestActivation = false

    /// Safe to call more than once; only the first call activates.
    func activate() {
        guard WCSession.isSupported(), !didRequestActivation else { return }
        didRequestActivation = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session
        restorePersistedFacts()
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
        var enriched = payload as [String: Any]
        enriched[WatchLanguage.key] = Localization.effective.code
        // The session too, not only the credentials: see WatchSession.
        if let session = KeychainSecureStore().read(key: StoreKeys.shared.SESSION) {
            enriched[WatchSession.key] = session
        }
        enriched[WatchDeveloper.key] = WatchDeveloper.isOn
        let transfer = session.transferUserInfo(enriched)
        lock.withLock {
            pendingTransfer = transfer
            pendingTransferDeviceId = lastWatchDeviceId
        }
        // The hand-off is also written down. The commit below happens in
        // `didFinish`, matched against an in-memory pointer - and a process
        // that dies between send and delivery loses both, while the system
        // daemon delivers the queued transfer anyway. The watch then holds the
        // card, the phone still says PHONE, and both draw codes until someone
        // notices. The marker lets the next launch finish the sentence.
        UserDefaults.standard.set(lastWatchDeviceId ?? "", forKey: "pendingTransferMarker")
        // The retained context as well, the way the sign-out already travels:
        // the queue survives the watch being far away, the context survives
        // this process dying before delivery - and on the simulator, where the
        // daemon "completes" queued transfers without delivering them, the
        // context is the only copy that actually arrives. The stamp guard on
        // the watch makes the duplicate harmless; the context always holds the
        // newest instruction, so replays re-apply only what is already true.
        try? session.updateApplicationContext(enriched)
        sendLive(enriched)
        // Set synchronously: this is only called from the UI, and the sheet
        // reads it on the very next render - an async hop would show one frame
        // of "done" before the wait had visibly begun.
        isTransferPending = true
        markSynced()
    }

    /// Gives the watch something to receive, so its delivery proves it is there
    /// - and vouches for its registration while it is at it.
    ///
    /// While the card is on the watch the phone sends it no snapshots, so
    /// without this there would be nothing in flight to confirm and the
    /// 48-hour window would rest entirely on someone opening the watch app.
    /// The same ride carries the phone's attestation: the fingerprint of the
    /// id the server reports and when the phone last asked, which is what the
    /// watch's own 48-hour lease runs on. Only the fingerprint travels; the id
    /// never crosses the link again after the transfer.
    func pingWatch() {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        let client = CoreEnvironment.client
        guard client.cardLocation == .watch else { return }
        var payload = WatchRequest.payload(WatchRequest.ping)
        if let attestation = client.attestation() {
            for (key, value) in WatchSync.shared.encodeAttest(
                fingerprint: attestation.fingerprint,
                verifiedAtMillis: attestation.verifiedAtMillis,
                custodyAtMillis: client.custodyChangedAtMillis
            ) {
                payload[key] = value
            }
            // The retained context as well: a watch that wakes with the phone
            // out of range still finds the newest attestation waiting. The
            // stored stamp keeps it from reading as a custody change.
            try? session.updateApplicationContext(payload)
        }
        let alreadyQueued = session.outstandingUserInfoTransfers.contains {
            $0.userInfo[WatchRequest.key] as? String == WatchRequest.ping
        }
        guard !alreadyQueued else { return }
        session.transferUserInfo(payload)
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
    /// The member closed the sheet before the watch took the card. A hand-off
    /// still in flight is cancelled; one already delivered is answered with
    /// a reclaim, so the watch lets go again whatever it did with it.
    func cancelTransfer() {
        let outstanding = lock.withLock { () -> WCSessionUserInfoTransfer? in
            let transfer = pendingTransfer
            pendingTransfer = nil
            pendingTransferDeviceId = nil
            return transfer
        }
        UserDefaults.standard.removeObject(forKey: "pendingTransferMarker")
        DispatchQueue.main.async { self.isTransferPending = false }
        guard let outstanding else { return }
        if outstanding.isTransferring {
            outstanding.cancel()
        } else {
            sendReclaim()
        }
    }

    func sendReclaim() {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        var payload = WatchSync.shared.encodeReclaim(custodyAtMillis: Self.freshCustodyStamp) as [String: Any]
        payload[WatchLanguage.key] = Localization.effective.code
        payload[WatchDeveloper.key] = WatchDeveloper.isOn
        let transfer = session.transferUserInfo(payload)
        lock.withLock { pendingReclaim = transfer }
        // Both channels, like the transfer and the sign-out. See sendTransfer.
        try? session.updateApplicationContext(payload)
        sendLive(payload)
        isReclaimPending = true // synchronous for the same reason as the transfer
        isReturnPending = CoreEnvironment.client.isAwaitingInstallationReturn
    }

    /// The return called off before the watch answered: the queued copy is
    /// withdrawn. The context still carries it, so a watch that wakes may
    /// take it anyway and hand the id back - and custody then follows the id.
    func cancelReclaim() {
        lock.withLock {
            pendingReclaim?.cancel()
            pendingReclaim = nil
        }
        isReclaimPending = false
        isReturnPending = CoreEnvironment.client.isAwaitingInstallationReturn
    }

    /// Tells the watch the card has been revoked.
    /// Tells the watch the account is gone, so it keeps nothing.
    ///
    /// Not a revoke: that leaves the card on screen so the watch can explain
    /// why it is dark, which is right when the card was taken away and wrong
    /// when there is no longer an account for it to belong to.
    func sendSignOut() {
        // The connection facts describe this account's watch; they go with it.
        forgetPersistedFacts()
        var payload = WatchSync.shared.encodeSignOut(custodyAtMillis: Self.freshCustodyStamp) as [String: Any]
        payload[WatchLanguage.key] = Localization.effective.code
        payload[WatchDeveloper.key] = WatchDeveloper.isOn
        guard let session, session.activationState == .activated, session.isPaired else { return }
        session.transferUserInfo(payload)
        // The retained context too, not only the queued transfer. A transfer
        // handed over microseconds before `exit(0)` - the factory reset does
        // exactly that - can die with the process, and then the watch never
        // hears a thing. The context is the system's own "latest truth" slot,
        // it is committed on this call, and a sign-out is precisely the latest
        // truth; the stamp guard on the watch drops whichever copy arrives
        // second.
        try? session.updateApplicationContext(payload)
        sendLive(payload)
    }

    /// - Parameter reason: what the watch should say about it. The wording for
    ///   "the card moved to another device" and "the card was taken back" is
    ///   not the same sentence, and the watch cannot work out which happened.
    func sendRevoke(reason: String) {
        // With the fingerprint of whatever the server names now, so a watch
        // cut off for "card elsewhere" can see for itself that the id it
        // holds is no longer the registered one.
        var payload = WatchSync.shared.encodeRevoke(
            custodyAtMillis: Self.freshCustodyStamp,
            reason: reason,
            fingerprint: CoreEnvironment.client.serverFingerprint
        ) as [String: Any]
        payload[WatchLanguage.key] = Localization.effective.code
        payload[WatchDeveloper.key] = WatchDeveloper.isOn
        guard let session, session.activationState == .activated, session.isPaired else { return }
        session.transferUserInfo(payload)
        // Both channels, like every other custody instruction. See sendTransfer.
        try? session.updateApplicationContext(payload)
        sendLive(payload)
    }

    /// The instruction as a live message too, when the watch app is up and
    /// reachable. The queued transfer and the context are delivered when
    /// the system gets to them, which for a watch app already on screen can
    /// be a while - the member saw the old state until the app was reopened.
    /// The stamp guard on the watch drops whichever copy arrives second.
    private func sendLive(_ payload: [String: Any]) {
        guard let session, session.isReachable else { return }
        session.sendMessage(payload, replyHandler: nil) { error in
            print("[watch-sync] live message failed: \(error.localizedDescription)")
        }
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
            guard let self else { return }
            // Answered before anything is loaded: with nobody signed in there is
            // no snapshot to send and the old code simply returned, which left a
            // watch that missed the sign-out showing yesterday's code for ever
            // and a refresh button that changed nothing. Saying it on every ask
            // makes the two ends converge instead of depending on one message
            // having been delivered.
            guard CoreEnvironment.client.isSignedIn else {
                // Once per signed-out spell, not once per ask: every send
                // clears the persisted facts and rewrites the retained context,
                // and a watch that checks in hourly does not need to be told
                // hourly. The flag resets the moment a signed-in payload goes
                // out again.
                if !self.signOutAnnounced {
                    self.signOutAnnounced = true
                    self.sendSignOut()
                }
                return
            }
            guard let snapshot = await self.loadSnapshot(forceRefresh: true) else { return }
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
            // Only a watch that is actually holding the card can have it taken
            // away. Recording REVOKED when custody is already on the phone
            // invents a hand-off that never happened - and since a fresh
            // sign-in has no virtual access yet, every signed-out-and-back-in
            // account arrived at Settings being told its watch had been
            // revoked, watch or no watch. The instruction still goes out: any
            // wrist holding a stale copy should drop it either way.
            if client.cardLocation == .watch { client.revokeFromWatch() }
            // Two different facts arrive here. Superseded means the card was
            // activated on some other device; a snapshot with no credential at
            // all means it is registered nowhere - which is where the phone
            // sits for the length of the setup wizard, and "card removed" was a
            // strange thing for a wrist to say about it.
            sendRevoke(reason: change == .superseded
                       ? WatchSync.shared.REASON_CARD_ELSEWHERE
                       : WatchSync.shared.REASON_NOT_SET_UP)
            return false
        }
        if client.cardLocation == .watch {
            // The card is the watch's, so no card goes out - but the phone
            // has just confirmed with the server that the registration is
            // still the pair's, and that is what the watch's lease runs on.
            pingWatch()
            return false
        }
        guard client.cardLocation == .phone else { return false }
        // And not while a hand-off is in flight: the retained context must not
        // be rewritten between sending the transfer and the watch confirming
        // it, whatever the stamps happen to say.
        guard !isTransferPending else { return false }
        send(snapshot)
        return true
    }

    private func push(_ snapshot: CardSnapshot, on session: WCSession) {
        signOutAnnounced = false
        let client = CoreEnvironment.client
        var payload: [String: Any] = [
            WatchSync.shared.VERSION_KEY: WatchSync.shared.PROTOCOL_VERSION,
            WatchSync.shared.SNAPSHOT_KEY: SnapshotCodec.shared.encode(snapshot: snapshot),
            // Says outright where the card is, rather than leaving the watch to
            // infer it from what this payload happens to contain. Stamped, so a
            // context set before a hand-off cannot undo it by arriving late.
            WatchSync.shared.CUSTODY_KEY: client.cardLocation.name,
            WatchSync.shared.CUSTODY_AT_KEY: client.custodyChangedAtMillis,
            // The wrist mirrors the phone's language, not the watch's system
            // one: the person reading both screens is one person, and a Czech
            // phone next to an English watch reads as a bug.
            WatchLanguage.key: Localization.effective.code,
            WatchDeveloper.key: WatchDeveloper.isOn,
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
            // Through reconcile, never straight to send: this completion can
            // land AFTER a transfer commits, and an unguarded send would then
            // publish a fresh-stamped custody=WATCH payload - to the retained
            // context and the cloud mirror - that flips other watches on the
            // account to "transferred" without a card ever being handed over.
            // reconcile holds the custody and pending-hand-off guards.
            DispatchQueue.main.async { _ = self?.reconcile(snapshot) }
        }
    }

    private func markSynced() {
        DispatchQueue.main.async {
            let now = Date()
            self.lastSyncedAt = now
            UserDefaults.standard.set(now, forKey: "lastSyncedAt")
        }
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
            // Remembered before it is refused: the contact gate asks who is
            // speaking, and a foreign watch that was never written down looked
            // exactly like the holder - its every delivery refreshed the
            // 48-hour clock the missing holder's revoke depends on.
            DispatchQueue.main.async { self.lastSpeakingWatchDeviceId = deviceId }
            return false
        }
        if let deviceId {
            client.recordWatchDeviceId(deviceId: deviceId)
            DispatchQueue.main.async {
                self.lastWatchDeviceId = deviceId
                self.lastSpeakingWatchDeviceId = deviceId
            }
        }
        noteContact()
        return true
    }

    /// Records that the watch spoke to us.
    ///
    /// It goes straight to the shared client rather than through the UI
    /// callback, because a background launch has no UI to install one - and
    /// that is exactly the launch a queued check-in arrives in.
    /// Whether contact evidence may be credited to the card's holder.
    ///
    /// Anonymous signals - a delivery completing, reachability flipping - come
    /// from whichever watch is actively paired, and while the card is on watch
    /// A a wearer using watch B kept refreshing the stamp: the 48-hour revoke
    /// window for the missing holder never opened. When the speaking watch is
    /// known to be foreign, its activity proves nothing about the holder.
    private var contactCountsForHolder: Bool {
        let client = CoreEnvironment.client
        guard client.cardLocation == .watch else { return true }
        guard let speaking = lastSpeakingWatchDeviceId else { return true }
        return !client.isForeignWatch(deviceId: speaking)
    }

    /// The watch most recently heard from, holder or not. Distinct from
    /// `lastWatchDeviceId`, which only ever holds an *admitted* watch and is
    /// what transfers are addressed to.
    private var lastSpeakingWatchDeviceId: String?

    private func noteContact() {
        guard contactCountsForHolder else { return }
        CoreEnvironment.client.recordWatchContact()
        let callback = onWatchContact
        DispatchQueue.main.async {
            callback?()
            self.refreshContactState()
        }
    }

    /// Restores what this screenful of facts remembers across launches: the
    /// stored last-contact stamp, and the last successful send to the watch.
    /// Called on activation, so Settings opens with history rather than blanks.
    func restorePersistedFacts() {
        refreshContactState()
        if lastSyncedAt == nil,
           let stored = UserDefaults.standard.object(forKey: "lastSyncedAt") as? Date {
            lastSyncedAt = stored
        }
        // A reclaim the last process started and the watch has not answered
        // yet: the wait survives a relaunch because the core's record does.
        isReturnPending = CoreEnvironment.client.isAwaitingInstallationReturn
    }

    /// Finishes a hand-off the last process started but did not live to
    /// commit. If the marker exists and the system no longer holds the
    /// transfer, it was delivered (or failed after the watch was told) - and
    /// between "watch may have the card, phone says PHONE" and the reverse,
    /// committing is the safe side: a phone that wrongly believes WATCH stops
    /// showing a code and offers Return to iPhone, while the wrong belief the
    /// other way puts live codes on two devices.
    private func settleInterruptedTransfer() {
        guard let marked = UserDefaults.standard.string(forKey: "pendingTransferMarker") else { return }
        let stillQueued = session?.outstandingUserInfoTransfers.contains { transfer in
            transfer.userInfo[WatchSync.shared.CUSTODY_KEY] as? String == CardLocation.watch.name
        } ?? false
        if stillQueued {
            // Re-adopt it as this process's pending hand-off so the UI shows it.
            lock.withLock {
                pendingTransfer = session?.outstandingUserInfoTransfers.first {
                    $0.userInfo[WatchSync.shared.CUSTODY_KEY] as? String == CardLocation.watch.name
                }
                pendingTransferDeviceId = marked.isEmpty ? nil : marked
            }
            DispatchQueue.main.async { self.isTransferPending = true }
            return
        }
        UserDefaults.standard.removeObject(forKey: "pendingTransferMarker")
        guard CoreEnvironment.client.cardLocation == .phone else { return }
        print("[watch-sync] committing a hand-off interrupted by process death")
        CoreEnvironment.client.transferToWatch(watchDeviceId: marked.isEmpty ? nil : marked)
    }

    /// Forgets them. The facts describe an account's watch relationship, so
    /// they go when the account does.
    func forgetPersistedFacts() {
        UserDefaults.standard.removeObject(forKey: "lastSyncedAt")
        // A hand-off the account started dies with the account. Left behind,
        // the marker had the next launch - possibly a different account -
        // committing a transfer nobody made.
        UserDefaults.standard.removeObject(forKey: "pendingTransferMarker")
        lock.withLock {
            pendingTransfer = nil
            pendingTransferDeviceId = nil
        }
        lastSyncedAt = nil
        lastWatchContactAt = nil
        DispatchQueue.main.async {
            self.isTransferPending = false
            self.isReturnPending = false
        }
    }

    private func refreshContactState() {
        let millis = CoreEnvironment.client.watchLastContactMillis?.int64Value
        lastWatchContactAt = millis.map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
}

extension PhoneConnectivity: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error {
            print("[watch-sync] activation failed: \(error)")
        }
        // Only here are the session's properties trustworthy - read before
        // activation completes, `outstandingUserInfoTransfers` is empty even
        // while the daemon still holds a queued hand-off, and settling against
        // that emptiness committed transfers that had not been delivered.
        if state == .activated {
            DispatchQueue.main.async { self.settleInterruptedTransfer() }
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
            if session.isReachable, self.contactCountsForHolder {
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
        } else if WatchRequest.isReturn(message) {
            acceptReturn(message)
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
        } else if WatchRequest.isReturn(userInfo) {
            acceptReturn(userInfo)
        }
    }

    /// The id coming home after a reclaim. Accepted only when it hashes to
    /// the fingerprint the phone kept; then the cached card draws a code
    /// again at once, and a plain sync goes out so the watch sees custody
    /// PHONE with the card whole - its cue to drop the copy it was holding
    /// for the answer. Works in a background launch, like every other path
    /// here: nothing reaches for a view model.
    private func acceptReturn(_ payload: [String: Any]) {
        guard let returned = WatchSync.shared.returnedInstallationId(payload: payload) else { return }
        let client = CoreEnvironment.client
        guard client.acceptReturnedInstallationId(installationId: returned) else {
            print("[watch-sync] the watch returned an id that is not this phone's; ignoring")
            return
        }
        // Custody follows the id: a return called off, then answered by the
        // watch after all, still ends with the card here.
        if client.cardLocation == .watch { client.reclaimToPhone() }
        DispatchQueue.main.async {
            self.isReturnPending = false
            self.isReclaimPending = false
            self.onInstallationReturned?()
            if let snapshot = client.cachedSnapshot() {
                self.reconcile(snapshot)
            }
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
        if error != nil {
            // A failed hand-off is over, not eternal: the old early return
            // left `isTransferPending` true for the rest of the run, with the
            // sheet promising a transfer nobody was making and the button dead.
            let failedTransfer = lock.withLock { () -> Bool in
                guard pendingTransfer === userInfoTransfer else { return false }
                pendingTransfer = nil
                pendingTransferDeviceId = nil
                return true
            }
            if failedTransfer
                || userInfoTransfer.userInfo[WatchSync.shared.CUSTODY_KEY] as? String == CardLocation.watch.name {
                UserDefaults.standard.removeObject(forKey: "pendingTransferMarker")
                DispatchQueue.main.async { self.isTransferPending = false }
            }
            let failedReclaim = lock.withLock { () -> Bool in
                guard pendingReclaim === userInfoTransfer else { return false }
                pendingReclaim = nil
                return true
            }
            if failedReclaim {
                DispatchQueue.main.async { self.isReclaimPending = false }
            }
            return
        }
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
            UserDefaults.standard.removeObject(forKey: "pendingTransferMarker")
            DispatchQueue.main.async { self.isTransferPending = false }
        } else if userInfoTransfer.userInfo[WatchSync.shared.CUSTODY_KEY] as? String == CardLocation.watch.name,
                  let marked = UserDefaults.standard.string(forKey: "pendingTransferMarker") {
            // A hand-off from a previous process: the pointer died with it,
            // but the payload says what this was and the marker says to whom.
            CoreEnvironment.client.transferToWatch(watchDeviceId: marked.isEmpty ? nil : marked)
            UserDefaults.standard.removeObject(forKey: "pendingTransferMarker")
            DispatchQueue.main.async { self.isTransferPending = false }
        }
    }
}
