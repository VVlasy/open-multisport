import Foundation
import Shared
import WatchConnectivity

/// Phone side of the phone-to-watch link.
///
/// The snapshot is pushed with `updateApplicationContext`, which keeps exactly
/// one latest value and delivers it whenever the watch next comes up - the
/// right semantics for "here is the current state of the card". The watch can
/// also ask for a fresh one while both are awake.
final class PhoneConnectivity: NSObject, ObservableObject {

    static let shared = PhoneConnectivity()

    @Published private(set) var isWatchAppInstalled = false
    @Published private(set) var lastSyncedAt: Date?

    /// Set by the app so an on-demand request from the watch can be answered.
    var snapshotProvider: (() async -> CardSnapshot?)?

    private var session: WCSession?

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session
    }

    /// Pushes the snapshot to the watch. Cheap and idempotent - call it after
    /// every refresh; WatchConnectivity coalesces on its own.
    func send(_ snapshot: CardSnapshot) {
        guard let session, session.activationState == .activated, session.isPaired else { return }
        let payload: [String: Any] = [
            WatchSync.shared.VERSION_KEY: WatchSync.shared.PROTOCOL_VERSION,
            WatchSync.shared.SNAPSHOT_KEY: SnapshotCodec.shared.encode(snapshot: snapshot),
        ]
        do {
            try session.updateApplicationContext(payload)
            lastSyncedAt = Date()
        } catch {
            // Not fatal: the watch keeps the snapshot it already has.
            print("[watch-sync] updateApplicationContext failed: \(error)")
        }
    }
}

extension PhoneConnectivity: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            self.isWatchAppInstalled = session.isWatchAppInstalled
        }
    }

    // Required on iOS so the session can be handed to a newly paired watch.
    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isWatchAppInstalled = session.isWatchAppInstalled
        }
    }

    /// The watch asking for a fresh snapshot.
    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        guard message["request"] as? String == "snapshot" else {
            replyHandler([:])
            return
        }
        Task {
            guard let snapshot = await snapshotProvider?() else {
                replyHandler([:])
                return
            }
            replyHandler([
                WatchSync.shared.VERSION_KEY: WatchSync.shared.PROTOCOL_VERSION,
                WatchSync.shared.SNAPSHOT_KEY: SnapshotCodec.shared.encode(snapshot: snapshot),
            ])
        }
    }
}
