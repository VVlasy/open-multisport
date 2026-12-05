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
///   - `transferUserInfo` - queued and guaranteed, in order. Used for revoke
///     and sign-out, which must not be coalesced away, and as the fallback for
///     a context that would not take.
///
/// Every watch mirrors the card; it never leaves the phone.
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

    /// When the watch last actually spoke to us.
    @Published private(set) var lastWatchContactAt: Date?

    @Published private(set) var lastSyncedAt: Date?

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

    /// Set by the app so the screen hears about contact.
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

    /// Pushes the snapshot to the watch, and to every Garmin: each is a mirror.
    func send(_ snapshot: CardSnapshot) {
        GarminConnectivity.shared.sendSync(snapshot)
        guard let session else { return }
        guard session.activationState == .activated else {
            lock.withLock { pendingSnapshot = snapshot }
            return
        }
        guard session.isPaired else { return }
        push(snapshot, on: session)
    }

    /// The stamp to put on a custody *instruction*.
    ///
    /// Deliberately `now` rather than the stored custody time, so it passes the
    /// watch's `newer than what I have` test. Plain snapshot syncs send the
    /// *stored* stamp, which is what lets a retained application context lose
    /// to a revoke sent after it was written. Instructions are news; syncs are
    /// state.
    private static var freshCustodyStamp: Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    /// Tells the watch the language and the look, right now, whatever custody
    /// says. Both ride on every card payload too, but a card payload is only
    /// written when there is a card the wrist may show, and a person who
    /// switches the look while the card is set up elsewhere should still see
    /// the change.
    ///
    /// Queued user info rather than the application context: the context is
    /// the custody slot, and a preferences-only context would replace the
    /// retained sign-out or revoke the watch replays on launch.
    func sendPreferences() {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        var payload: [String: Any] = [
            WatchLanguage.key: Localization.effective.code,
            WatchTheme.key: Appearance.theme.rawValue,
        ]
        payload.merge(Self.walletFields) { _, new in new }
        session.transferUserInfo(payload)
    }

    /// The person's own cards and the default card, for every payload: the
    /// watch lists the whole wallet. Stamped now, so the newest copy wins on
    /// the watch whichever channel it came by. See `WatchWallet`.
    private static var walletFields: [String: Any] {
        WatchWallet.fields(cards: CoreEnvironment.localCards().list(), defaultCard: DefaultCard.stored)
    }

    /// Tells the watch the account is gone, so it keeps nothing.
    ///
    /// Not a revoke: that leaves the card on screen so the watch can explain
    /// why it is dark, which is right when the card went elsewhere and wrong
    /// when there is no longer an account for it to belong to.
    func sendSignOut() {
        // The connection facts describe this account's watch; they go with it.
        forgetPersistedFacts()
        let stamp = Self.freshCustodyStamp
        GarminConnectivity.shared.sendSignOut(stamp: stamp)
        var payload = WatchSync.shared.encodeSignOut(custodyAtMillis: stamp) as [String: Any]
        payload[WatchLanguage.key] = Localization.effective.code
        payload[WatchTheme.key] = Appearance.theme.rawValue
        payload.merge(Self.walletFields) { _, new in new }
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
    }

    /// Tells the watch the card is not usable here: activated on another
    /// device, or not set up anywhere yet.
    /// - Parameter reason: which of the two, so the watch says the same as the
    ///   phone; it cannot work out which happened.
    func sendRevoke(reason: String) {
        let stamp = Self.freshCustodyStamp
        GarminConnectivity.shared.sendRevoke(reason: reason, stamp: stamp)
        var payload = WatchSync.shared.encodeRevoke(
            custodyAtMillis: stamp,
            reason: reason
        ) as [String: Any]
        payload[WatchLanguage.key] = Localization.effective.code
        payload[WatchTheme.key] = Appearance.theme.rawValue
        payload.merge(Self.walletFields) { _, new in new }
        guard let session, session.activationState == .activated, session.isPaired else { return }
        session.transferUserInfo(payload)
        // Both channels, like the sign-out: the queue survives the watch being
        // far away, the context survives this process dying before delivery,
        // and the stamp guard on the watch makes the duplicate harmless.
        try? session.updateApplicationContext(payload)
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
        send(snapshot)
        return true
    }

    private func push(_ snapshot: CardSnapshot, on session: WCSession) {
        signOutAnnounced = false
        let client = CoreEnvironment.client
        var payload: [String: Any] = [
            WatchSync.shared.VERSION_KEY: WatchSync.shared.PROTOCOL_VERSION,
            WatchSync.shared.SNAPSHOT_KEY: SnapshotCodec.shared.encode(snapshot: snapshot),
            // Says outright that the card is usable, rather than leaving the
            // watch to infer it from what this payload happens to contain.
            // Stamped, so a context set before a revoke cannot undo it by
            // arriving late.
            WatchSync.shared.CUSTODY_KEY: CardLocation.phone.name,
            WatchSync.shared.CUSTODY_AT_KEY: client.custodyChangedAtMillis,
            // The wrist mirrors the phone's language, not the watch's system
            // one: the person reading both screens is one person, and a Czech
            // phone next to an English watch reads as a bug.
            WatchLanguage.key: Localization.effective.code,
            // And the phone's look, for the same reason.
            WatchTheme.key: Appearance.theme.rawValue,
        ]
        if let avatar = avatarData(for: snapshot) {
            payload[WatchAvatar.key] = avatar
        }
        if let art = cardArtData(for: snapshot) {
            payload[WatchCardArt.key] = art
        }
        payload.merge(Self.walletFields) { _, new in new }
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
            // Through reconcile, never straight to send: the card can have
            // moved to another device while the photo was downloading.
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

    /// Records that the watch spoke to us, for the "last seen" line.
    ///
    /// It goes straight to the shared client rather than through the UI
    /// callback, because a background launch has no UI to install one - and
    /// that is exactly the launch a queued check-in arrives in. Every watch is
    /// a mirror, so any watch counts.
    private func noteContact() {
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
    }

    /// Forgets them. The facts describe an account's watch relationship, so
    /// they go when the account does.
    func forgetPersistedFacts() {
        UserDefaults.standard.removeObject(forKey: "lastSyncedAt")
        lastSyncedAt = nil
        lastWatchContactAt = nil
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
        noteContact()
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
        noteContact()
        if WatchRequest.isSnapshotRequest(message) {
            serveSnapshotRequest()
        }
    }

    /// The background-capable half of the same request. The watch queues this
    /// when the phone is not reachable; iOS launches us to deliver it, and the
    /// answer goes back as an application context the watch picks up on its own
    /// next wake. That round trip needs neither app to be on screen.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        noteContact()
        if WatchRequest.isSnapshotRequest(userInfo) {
            serveSnapshotRequest()
        }
    }

    /// A queued instruction reaching the watch is contact evidence in its own
    /// right, and the only kind that needs nobody to open anything.
    func session(
        _ session: WCSession,
        didFinish userInfoTransfer: WCSessionUserInfoTransfer,
        error: Error?
    ) {
        guard error == nil else { return }
        noteContact()
    }
}
