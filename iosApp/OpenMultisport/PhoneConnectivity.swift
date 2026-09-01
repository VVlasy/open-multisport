import Foundation
import Shared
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

    @Published private(set) var isWatchAppInstalled = false
    @Published private(set) var isWatchReachable = false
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
            credentialsJson: credentialsJson
        )
        // Guaranteed delivery: a transfer command must survive the watch being
        // out of range, and must not be replaced by a later plain sync.
        session.transferUserInfo(payload as [String: Any])
        markSynced()
    }

    /// Tells the watch the card has been revoked.
    func sendRevoke() {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        session.transferUserInfo(WatchSync.shared.encodeRevoke() as [String: Any])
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
            self.send(snapshot)
        }
    }

    private func push(_ snapshot: CardSnapshot, on session: WCSession) {
        let payload: [String: Any] = [
            WatchSync.shared.VERSION_KEY: WatchSync.shared.PROTOCOL_VERSION,
            WatchSync.shared.SNAPSHOT_KEY: SnapshotCodec.shared.encode(snapshot: snapshot),
        ]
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

    private func markSynced() {
        DispatchQueue.main.async { self.lastSyncedAt = Date() }
    }

    private func noteContact() {
        let callback = onWatchContact
        DispatchQueue.main.async { callback?() }
    }
}

extension PhoneConnectivity: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error {
            print("[watch-sync] activation failed: \(error)")
        }
        DispatchQueue.main.async {
            self.isWatchAppInstalled = session.isWatchAppInstalled
            self.isWatchReachable = session.isReachable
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
            replyHandler([
                WatchSync.shared.VERSION_KEY: WatchSync.shared.PROTOCOL_VERSION,
                WatchSync.shared.SNAPSHOT_KEY: SnapshotCodec.shared.encode(snapshot: snapshot),
            ])
            // Also leave it in the application context, so a watch that cold
            // starts later finds it without having to ask again.
            self.send(snapshot)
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
}
