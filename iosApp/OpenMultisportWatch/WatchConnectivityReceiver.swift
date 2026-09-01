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

    /// False until the session has activated and reachability actually means
    /// something. Without it the watch flashes "phone not nearby" every launch.
    @Published private(set) var isSessionReady = false
    @Published private(set) var isTransferred = false
    @Published private(set) var isRevoked = false
    @Published private(set) var isRevokeAcknowledged = false

    /// Called on the main actor whenever a newer snapshot arrives.
    var onSnapshot: ((CardSnapshot) -> Void)?
    /// Called when revocation is received.
    var onRevoke: (() -> Void)?
    /// Called when the phone takes the card back. The card stays; only custody
    /// changes, so the watch is a mirror again rather than an independent holder.
    var onReclaim: (() -> Void)?
    /// Called when a newer holder photo arrives.
    var onAvatar: ((Data) -> Void)?
    /// Called with (isPhoneReachable, isSessionReady) whenever either changes.
    var onReachabilityChange: ((Bool, Bool) -> Void)?

    /// The watch holds one card at a time, so it does not need to key the photo
    /// by provider the way the phone does.
    private let avatarProviderId = "watch"

    /// Identifies this watch to the phone, so a card handed to one watch is not
    /// silently picked up by another paired one. Stable per device for as long
    /// as the app stays installed - a reinstall looks like a different watch,
    /// which is the safe direction to be wrong in.
    private var deviceId: String? {
        WKInterfaceDevice.current().identifierForVendor?.uuidString
    }

    /// Asks the session directly rather than trusting the last delegate
    /// callback. `sessionReachabilityDidChange` is the normal way to hear about
    /// a phone going away, but it is a notification, not a guarantee - and a
    /// missed one would leave a code on screen that custody says to hide.
    var isPhoneReachableNow: Bool {
        session?.isReachable ?? false
    }

    /// Likewise for activation. If this were only ever set from the delegate
    /// and that callback were missed, the watch would sit in "do not know yet"
    /// forever - and "do not know" shows the code, so a missed callback would
    /// silently defeat the custody rule.
    var isSessionReadyNow: Bool {
        session?.activationState == .activated
    }

    /// The last photo the phone sent, from disk. Works with no phone nearby.
    func cachedAvatar() -> Data? {
        WatchAvatar.Cache.load(for: avatarProviderId)
    }

    private var session: WCSession?
    private var didRequestActivation = false

    /// Set when a refresh is wanted before the session can carry it, and
    /// retried the moment activation or reachability says it can.
    private var pendingRefresh = false
    private var pendingCheckIn = false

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

    private var regionURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("region.txt")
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

    /// The provider region the phone was signed in to, for the watch's own API
    /// calls. Defaults to the first region rather than failing outright.
    func storedRegion() -> String {
        (try? String(contentsOf: regionURL, encoding: .utf8)) ?? "cz"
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
        session.sendMessage(WatchRequest.payload(WatchRequest.snapshot, deviceId: deviceId), replyHandler: { [weak self] reply in
            self?.handle(payload: reply)
        }, errorHandler: { [weak self] error in
            print("[watch-sync] live refresh failed: \(error); queueing instead")
            guard let self, let session = self.session else { return }
            self.queueRefresh(on: session)
        })
    }

    /// Tells the phone the watch is alive and still holding the card.
    ///
    /// Nothing else does this once the card has been transferred: the watch
    /// stops asking for snapshots, so without a check-in the phone would never
    /// record contact - it would show the watch as disconnected the moment the
    /// display slept, and would offer to revoke a watch in daily use after 48
    /// hours. Queued rather than live, so it works with the phone app closed.
    func sendCheckIn() {
        guard let session, session.activationState == .activated else {
            pendingCheckIn = true
            return
        }
        pendingCheckIn = false
        queue(WatchRequest.payload(WatchRequest.checkIn, deviceId: deviceId), on: session)
    }

    private func queueRefresh(on session: WCSession) {
        queue(WatchRequest.payload(WatchRequest.snapshot, deviceId: deviceId), on: session)
    }

    /// Queues at most one outstanding request of each kind, so a watch that is
    /// out of range for a while does not hand the phone a backlog to answer.
    private func queue(_ request: [String: Any], on session: WCSession) {
        let kind = request[WatchRequest.key] as? String
        let alreadyQueued = session.outstandingUserInfoTransfers.contains {
            $0.userInfo[WatchRequest.key] as? String == kind
        }
        guard !alreadyQueued else { return }
        session.transferUserInfo(request)
    }

    private func handle(payload: [String: Any]) {
        // Check for revoke first.
        if WatchSync.shared.isRevoke(payload: payload) {
            persistState(transferred: false, revoked: true, acknowledged: false)
            clearCredentials()
            // The cached card has to go with it. Leaving it on disk would mean
            // a revoked watch shows the code again the moment the notice is
            // dismissed, or at the next launch - which is the whole thing
            // revocation exists to stop.
            try? FileManager.default.removeItem(at: cacheURL)
            try? FileManager.default.removeItem(at: regionURL)
            WatchAvatar.Cache.delete(for: avatarProviderId)
            DispatchQueue.main.async {
                self.isTransferred = false
                self.isRevoked = true
                self.onRevoke?()
            }
            return
        }

        // The phone taking the card back. Not a revoke: the card stays.
        if WatchSync.shared.isReclaim(payload: payload) {
            persistState(transferred: false, revoked: false, acknowledged: false)
            clearCredentials()
            DispatchQueue.main.async {
                self.isTransferred = false
                self.isRevoked = false
                self.onReclaim?()
            }
        }

        // A plain snapshot - one with no transfer key - can only have come
        // from a phone that still holds the card: `reconcile` refuses to sync
        // otherwise. So receiving one is proof this watch is a mirror, and the
        // custody flag is corrected from it rather than being trusted to have
        // stayed right across app versions and failed reclaims.
        if !WatchSync.shared.isTransfer(payload: payload),
           payload[WatchSync.shared.SNAPSHOT_KEY] is String,
           isTransferred {
            persistState(transferred: false, revoked: isRevoked, acknowledged: isRevokeAcknowledged)
            DispatchQueue.main.async {
                self.isTransferred = false
                self.onReclaim?()
            }
        }

        // Check for transfer.
        if WatchSync.shared.isTransfer(payload: payload) {
            if let creds = WatchSync.shared.credentials(payload: payload), !creds.isEmpty {
                try? creds.write(to: credentialsURL, atomically: true, encoding: .utf8)
            }
            if let region = WatchSync.shared.region(payload: payload), !region.isEmpty {
                try? region.write(to: regionURL, atomically: true, encoding: .utf8)
            }
            persistState(transferred: true, revoked: false, acknowledged: false)
            DispatchQueue.main.async {
                self.isTransferred = true
                self.isRevoked = false
            }
        }

        // The photo rides along with the card and is kept whether or not the
        // rest of the payload turns out to be usable.
        if let avatar = payload[WatchAvatar.key] as? Data, !avatar.isEmpty {
            WatchAvatar.Cache.save(avatar, for: avatarProviderId)
            DispatchQueue.main.async { self.onAvatar?(avatar) }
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

    private func persistState(transferred: Bool, revoked: Bool, acknowledged: Bool) {
        let flags = [
            transferred ? "transferred" : "",
            revoked ? "revoked" : "",
            acknowledged ? "acknowledged" : "",
        ]
        try? flags.joined(separator: "|").write(to: stateURL, atomically: true, encoding: .utf8)
    }

    /// Remembers that the wearer has already read the removal notice, so it is
    /// shown once rather than at every launch for as long as the state lasts.
    func acknowledgeRevoke() {
        isRevokeAcknowledged = true
        persistState(transferred: isTransferred, revoked: isRevoked, acknowledged: true)
    }

    private func loadPersistedState() {
        guard let state = try? String(contentsOf: stateURL, encoding: .utf8) else { return }
        isTransferred = state.contains("transferred")
        isRevoked = state.contains("revoked")
        isRevokeAcknowledged = state.contains("acknowledged")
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
            self.isSessionReady = (state == .activated)
            self.isPhoneReachable = session.isReachable
            self.onReachabilityChange?(self.isPhoneReachable, self.isSessionReady)
            if self.pendingRefresh { self.requestRefresh() }
            // Every launch of the watch app is a contact worth recording.
            self.sendCheckIn()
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
            self.onReachabilityChange?(self.isPhoneReachable, self.isSessionReady)
            guard session.isReachable else { return }
            if self.pendingRefresh { self.requestRefresh() }
            if self.pendingCheckIn { self.sendCheckIn() }
        }
    }
}
