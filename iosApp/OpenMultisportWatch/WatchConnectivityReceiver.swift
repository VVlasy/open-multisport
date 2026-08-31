import Foundation
import Shared
import WatchConnectivity

/// Watch side of the link.
///
/// Whatever arrives is written to disk immediately, so the card is on screen at
/// the next launch before WatchConnectivity has even activated. That is the
/// difference between a watch app that is useful at a turnstile and one that
/// spins.
final class WatchConnectivityReceiver: NSObject, ObservableObject {

    static let shared = WatchConnectivityReceiver()

    @Published private(set) var isPhoneReachable = false

    /// Called on the main actor whenever a newer snapshot arrives.
    var onSnapshot: ((CardSnapshot) -> Void)?

    private var session: WCSession?

    private var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("snapshot.json")
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session

        // Anything already waiting in the application context.
        handle(payload: session.receivedApplicationContext)
    }

    /// The last snapshot the watch saw, from disk. Works with no phone nearby.
    func cachedSnapshot() -> CardSnapshot? {
        guard let text = try? String(contentsOf: cacheURL, encoding: .utf8) else { return nil }
        return SnapshotCodec.shared.decode(text: text)
    }

    /// Asks the phone for a fresh snapshot. Silently does nothing if unreachable.
    func requestRefresh() {
        guard let session, session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(["request": "snapshot"], replyHandler: { [weak self] reply in
            self?.handle(payload: reply)
        }, errorHandler: { error in
            print("[watch-sync] refresh request failed: \(error)")
        })
    }

    private func handle(payload: [String: Any]) {
        guard let text = payload[WatchSync.shared.SNAPSHOT_KEY] as? String else { return }
        let version = (payload[WatchSync.shared.VERSION_KEY] as? Int) ?? Int(WatchSync.shared.PROTOCOL_VERSION)
        guard version <= Int(WatchSync.shared.PROTOCOL_VERSION) else {
            // A newer phone build: keep what we have rather than half-read it.
            return
        }
        guard let snapshot = SnapshotCodec.shared.decode(text: text) else { return }

        try? text.write(to: cacheURL, atomically: true, encoding: .utf8)
        DispatchQueue.main.async {
            self.onSnapshot?(snapshot)
        }
    }
}

extension WatchConnectivityReceiver: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.isPhoneReachable = session.isReachable }
        handle(payload: session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(payload: applicationContext)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handle(payload: userInfo)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.isPhoneReachable = session.isReachable }
    }
}
