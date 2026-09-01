import Foundation
import Shared
import WatchConnectivity
import WatchKit

/// Watch side of the link.
///
/// Whatever arrives is written to disk immediately, so the card is on screen at
/// the next launch before WatchConnectivity has even activated. That is the
/// difference between a watch app that is useful at a turnstile and one that
/// spins.
///
/// When a transfer message arrives, the watch stores credentials for independent
/// API auth. When a revoke message arrives, the watch blocks QR display.
final class WatchConnectivityReceiver: NSObject, ObservableObject {

    static let shared = WatchConnectivityReceiver()

    @Published private(set) var isPhoneReachable = false
    @Published private(set) var isTransferred = false
    @Published private(set) var isRevoked = false

    /// Called on the main actor whenever a newer snapshot arrives.
    var onSnapshot: ((CardSnapshot) -> Void)?
    /// Called when revocation is received.
    var onRevoke: (() -> Void)?

    private var session: WCSession?
    private var didRequestActivation = false

    /// Set when a refresh is wanted before the session can carry it, and
    /// retried the moment activation or reachability says it can.
    private var pendingRefresh = false

    /// Background wakes we have been handed but must not finish yet.
    private var heldTasks: [WKWatchConnectivityRefreshBackgroundTask] = []
    private var drainAttempts = 0

    private var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("snapshot.json")
    }

    private var credentialsURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("credentials.json")
    }

    private var stateURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("transfer_state.json")
    }

    /// Safe to call more than once - the app delegate calls it at launch, and
    /// the card model calls it again when the view comes up.
    func activate() {
        loadPersistedState()
        guard WCSession.isSupported() else { return }
        guard !didRequestActivation else {
            // Already live; just re-read whatever the system is holding for us.
            if let session { handle(payload: session.receivedApplicationContext) }
            return
        }
        didRequestActivation = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session

        handle(payload: session.receivedApplicationContext)
    }

    /// Takes ownership of a background wake, to be completed once the session
    /// has nothing left to deliver.
    func hold(_ task: WKWatchConnectivityRefreshBackgroundTask) {
        DispatchQueue.main.async {
            self.heldTasks.append(task)
            self.drainHeldTasks()
        }
    }

    /// Completing a connectivity task early truncates delivery; never
    /// completing it gets the app throttled. So: wait for the session to go
    /// quiet, but not forever.
    private func drainHeldTasks() {
        guard !heldTasks.isEmpty else {
            drainAttempts = 0
            return
        }
        let settled = session?.activationState == .activated && session?.hasContentPending == false
        if !settled, drainAttempts < 20 {
            drainAttempts += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.drainHeldTasks()
            }
            return
        }
        let tasks = heldTasks
        heldTasks.removeAll()
        drainAttempts = 0
        tasks.forEach { $0.setTaskCompletedWithSnapshot(false) }
    }

    /// The last snapshot the watch saw, from disk. Works with no phone nearby.
    func cachedSnapshot() -> CardSnapshot? {
        guard let text = try? String(contentsOf: cacheURL, encoding: .utf8) else { return nil }
        return SnapshotCodec.shared.decode(text: text)
    }

    /// Stored credentials for independent API auth.
    func storedCredentials() -> String? {
        try? String(contentsOf: credentialsURL, encoding: .utf8)
    }

    /// Asks the phone for a fresh snapshot.
    ///
    /// `sendMessage` is the fast path and only works while the phone is
    /// reachable. When it is not, the request is queued instead: iOS launches
    /// the phone app in the background to deliver it, and the answer comes back
    /// as an application context this watch picks up on its own next wake. That
    /// round trip needs neither app to be on screen - which is the whole point.
    func requestRefresh() {
        guard let session, session.activationState == .activated else {
            pendingRefresh = true
            return
        }
        pendingRefresh = false

        guard session.isReachable else {
            queueRefresh(on: session)
            return
        }
        session.sendMessage(WatchRequest.payload, replyHandler: { [weak self] reply in
            self?.handle(payload: reply)
        }, errorHandler: { [weak self] error in
            print("[watch-sync] live refresh failed: \(error); queueing instead")
            guard let self, let session = self.session else { return }
            self.queueRefresh(on: session)
        })
    }

    /// Queues at most one outstanding request, so a watch that is out of range
    /// for a while does not hand the phone a backlog to answer.
    private func queueRefresh(on session: WCSession) {
        let alreadyQueued = session.outstandingUserInfoTransfers.contains {
            WatchRequest.isSnapshotRequest($0.userInfo)
        }
        guard !alreadyQueued else { return }
        session.transferUserInfo(WatchRequest.payload)
    }

    private func handle(payload: [String: Any]) {
        // Check for revoke first.
        if WatchSync.shared.isRevoke(payload: payload) {
            persistState(transferred: false, revoked: true)
            clearCredentials()
            DispatchQueue.main.async {
                self.isTransferred = false
                self.isRevoked = true
                self.onRevoke?()
            }
            return
        }

        // Check for transfer.
        if WatchSync.shared.isTransfer(payload: payload) {
            if let creds = WatchSync.shared.credentials(payload: payload), !creds.isEmpty {
                try? creds.write(to: credentialsURL, atomically: true, encoding: .utf8)
            }
            persistState(transferred: true, revoked: false)
            DispatchQueue.main.async {
                self.isTransferred = true
                self.isRevoked = false
            }
        }

        // Process snapshot.
        guard let text = payload[WatchSync.shared.SNAPSHOT_KEY] as? String else { return }
        let version = (payload[WatchSync.shared.VERSION_KEY] as? Int) ?? Int(WatchSync.shared.PROTOCOL_VERSION)
        guard version <= Int(WatchSync.shared.PROTOCOL_VERSION) else { return }
        guard let snapshot = SnapshotCodec.shared.decode(text: text) else { return }

        try? text.write(to: cacheURL, atomically: true, encoding: .utf8)
        DispatchQueue.main.async {
            self.onSnapshot?(snapshot)
            self.drainHeldTasks()
        }
    }

    private func persistState(transferred: Bool, revoked: Bool) {
        let state = "\(transferred ? "transferred" : "")|\(revoked ? "revoked" : "")"
        try? state.write(to: stateURL, atomically: true, encoding: .utf8)
    }

    private func loadPersistedState() {
        guard let state = try? String(contentsOf: stateURL, encoding: .utf8) else { return }
        isTransferred = state.contains("transferred")
        isRevoked = state.contains("revoked")
    }

    private func clearCredentials() {
        try? FileManager.default.removeItem(at: credentialsURL)
    }
}

extension WatchConnectivityReceiver: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error {
            print("[watch-sync] activation failed: \(error)")
        }
        DispatchQueue.main.async {
            self.isPhoneReachable = session.isReachable
            if self.pendingRefresh { self.requestRefresh() }
            self.drainHeldTasks()
        }
        handle(payload: session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(payload: applicationContext)
        // `handle` bails early on a revoke or an unusable payload, so finish any
        // held wake from here rather than from inside it.
        DispatchQueue.main.async { self.drainHeldTasks() }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handle(payload: userInfo)
        DispatchQueue.main.async { self.drainHeldTasks() }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPhoneReachable = session.isReachable
            if session.isReachable, self.pendingRefresh { self.requestRefresh() }
        }
    }
}
