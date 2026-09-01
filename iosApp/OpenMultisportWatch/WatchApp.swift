import Shared
import SwiftUI
import UIKit

@main
struct OpenMultisportWatchApp: App {

    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @StateObject private var model = WatchCardModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchCardScreen()
                .environmentObject(model)
                .task { model.start() }
                // `.task` runs once, when the view first appears. Coming back
                // from a wrist-down sleep does not re-run it, so without this
                // nothing tells the model that time has passed.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.resume() } else { model.suspend() }
                }
        }
    }
}

/// Watch-side model.
///
/// In PHONE mode, it shows whatever the phone sent.
/// In TRANSFERRED mode, it can auth independently against the API.
/// In REVOKED mode, it blocks the QR code.
@MainActor
final class WatchCardModel: ObservableObject {

    @Published private(set) var snapshot: CardSnapshot?
    @Published private(set) var code: RenderedCode?
    @Published private(set) var isPhoneReachable = false
    @Published private(set) var isRevoked = false

    /// The revoke notice is a one-time message, not a permanent state of the
    /// screen: once the wearer has read it there is nothing to do on the watch,
    /// so let them put it away and see the ordinary empty state.
    @Published private(set) var isRevokeAcknowledged = false
    @Published private(set) var isSessionReady = false
    @Published private(set) var isTransferred = false

    /// The holder photo the phone sent, kept on disk so it is on screen at
    /// launch with no phone in range.
    @Published private(set) var avatar: UIImage?

    private let receiver = WatchConnectivityReceiver.shared
    private var ticker: Timer?

    /// What to say about the photo, or nil when there is nothing to say.
    ///
    /// Only the unhappy cases get words: at a desk the photo is either accepted
    /// or it is a conversation, and a "verified" line every time would train
    /// people to stop reading it.
    var photoWarning: String? {
        switch snapshot?.photoVerificationStatus?.name {
        case "REJECTED": return "Photo rejected — fix it on your iPhone"
        case "UNVERIFIED", "REVERIFICATION": return "Photo awaiting verification"
        default: return nil
        }
    }

    var holderName: String? {
        snapshot?.card.holderName ?? snapshot?.member?.displayName
    }

    var lastUpdated: Date? {
        snapshot.map { Date(timeIntervalSince1970: Double($0.generatedAtMillis) / 1000) }
    }

    /// True for a code the device re-derives from the clock alone, so there is
    /// no countdown to show - see `CardModel.isLiveCode`.
    var isLiveCode: Bool {
        guard let credential = snapshot?.credential else { return false }
        if credential is CheckInCredentialMultisport { return true }
        if let rotating = credential as? CheckInCredentialRotating { return rotating.periodSeconds <= 2 }
        return false
    }

    var codeRefreshInterval: TimeInterval { isLiveCode ? CardModel.liveCodeInterval : 1 }

    /// Whether the code may be shown here at all.
    ///
    /// A transferred watch holds the card and shows it come what may - that is
    /// what the transfer is for. Otherwise the phone is the holder and this is
    /// only a mirror, so the code is shown while the phone is nearby and not
    /// otherwise. Two devices showing a code from opposite sides of a building
    /// is the thing custody exists to prevent.
    var canShowCode: Bool {
        if isTransferred { return true }
        if !isSessionReady { return true } // not known yet; do not flash a warning
        return isPhoneReachable
    }

    /// True when the phone must be reachable to get a usable code.
    var needsPhone: Bool {
        if isTransferred { return false }
        guard let snapshot else { return true }
        return CheckInCodeEngine.shared.needsRefresh(
            credential: snapshot.credential,
            nowMillis: Int64(Date().timeIntervalSince1970 * 1000),
            leadSeconds: 20
        )
    }

    func start() {
        if let cached = receiver.cachedSnapshot() {
            apply(cached)
        }
        if let cachedAvatar = receiver.cachedAvatar() {
            avatar = WatchAvatar.decode(cachedAvatar)
        }
        isTransferred = receiver.isTransferred
        isRevoked = receiver.isRevoked
        isRevokeAcknowledged = receiver.isRevokeAcknowledged

        receiver.onSnapshot = { [weak self] snapshot in
            self?.apply(snapshot)
        }
        // Reachability must not depend on the ticker: it decides whether the
        // code may be shown at all, and a stalled ticker would freeze it.
        receiver.onReachabilityChange = { [weak self] reachable, ready in
            self?.isPhoneReachable = reachable
            self?.isSessionReady = ready
        }
        receiver.onAvatar = { [weak self] data in
            self?.avatar = WatchAvatar.decode(data)
        }
        receiver.onReclaim = { [weak self] in
            // The card stays; only custody changed. Back to being a mirror.
            self?.isTransferred = false
            self?.isRevoked = false
        }
        receiver.onRevoke = { [weak self] in
            guard let self else { return }
            self.isRevoked = true
            self.isTransferred = false
            // A fresh revoke is worth showing again even if an older one was
            // already dismissed.
            self.isRevokeAcknowledged = false
            // Drop the card itself, not just the banner over it.
            self.snapshot = nil
            self.code = nil
            self.avatar = nil
            self.ticker?.invalidate()
            self.ticker = nil
        }
        receiver.activate()
        receiver.sendCheckIn()
        if !isTransferred {
            receiver.requestRefresh()
        }
        startTicking()
    }

    /// Called when the app comes back to the front.
    ///
    /// A suspended app has no run loop, so the ticker does not fire while the
    /// wrist is down, and watchOS does not reliably restart a repeating timer
    /// afterwards. More basic than that: a code derived from the clock is stale
    /// the moment the app stops recomputing it, so waking has to redraw at once
    /// rather than wait for a tick that may never arrive.
    func resume() {
        receiver.activate()
        isPhoneReachable = receiver.isPhoneReachable
        isSessionReady = receiver.isSessionReady
        recompute()
        startTicking()
        receiver.sendCheckIn()
        if !isTransferred {
            receiver.requestRefresh()
        }
    }

    /// Nothing worth drawing while the screen is off.
    func suspend() {
        ticker?.invalidate()
        ticker = nil
    }

    func acknowledgeRevoke() {
        isRevokeAcknowledged = true
        receiver.acknowledgeRevoke()
    }

    func refresh() {
        if isTransferred {
            Task { await refreshFromAPI() }
        } else {
            receiver.requestRefresh()
        }
    }

    private func refreshFromAPI() async {
        guard let credsJson = receiver.storedCredentials() else { return }
        guard let client = makeWatchClient(credentialsJson: credsJson) else { return }
        let result = try? await client.reloadSnapshot()
        if let snapshot = result?.snapshot {
            apply(snapshot)
        }
    }

    private func makeWatchClient(credentialsJson: String) -> OpenMultisportClient? {
        let endpoints = MultisportEndpoints.companion.CZ
        let provider = MultisportProvider(
            endpoints: endpoints,
            api: ApiClient(
                baseUrl: endpoints.baseUrl,
                userAgent: endpoints.userAgent,
                staticHeaders: endpoints.staticHeaders,
                enableLogging: false,
                timeoutMillis: 20_000,
                client: nil
            ),
            clock: SystemClock.shared
        )
        let store = WatchFileStore(credentialsJson: credentialsJson)
        return OpenMultisportClient(
            provider: provider,
            secureStore: store,
            clock: SystemClock.shared
        )
    }

    private func apply(_ snapshot: CardSnapshot) {
        self.snapshot = snapshot
        recompute()
        startTicking() // the interval depends on which credential arrived
    }

    private func recompute() {
        guard let snapshot else { return }
        code = CheckInCodeEngine.shared.render(
            credential: snapshot.credential,
            nowMillis: Int64(Date().timeIntervalSince1970 * 1000),
            serverTime: false
        )
        isPhoneReachable = receiver.isPhoneReachable
        isSessionReady = receiver.isSessionReady
    }

    /// Once a second, in `.common` mode so a scroll of the card screen does not
    /// stall it. docs/WATCH.md calls for exactly this: the watch advances the
    /// code from its own clock, and nothing else has to happen for it to work.
    private func startTicking() {
        ticker?.invalidate()
        let timer = Timer(timeInterval: codeRefreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recompute() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }
}

/// A simple file-backed SecureStore for the watch's independent auth.
final class WatchFileStore: NSObject, SecureStore {
    private var values: [String: String]

    init(credentialsJson: String) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.values = [:]
        super.init()
        // Pre-populate credentials so the client can sign in.
        values[StoreKeys.shared.CREDENTIALS] = credentialsJson
        // Load any persisted session.
        let sessionURL = base.appendingPathComponent("watch_session.json")
        if let sessionData = try? String(contentsOf: sessionURL, encoding: .utf8) {
            values[StoreKeys.shared.SESSION] = sessionData
        }
    }

    func read(key: String) -> String? { values[key] }

    func write(key: String, value: String) {
        values[key] = value
        if key == StoreKeys.shared.SESSION {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let url = base.appendingPathComponent("watch_session.json")
            try? value.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func delete(key: String) {
        values.removeValue(forKey: key)
        if key == StoreKeys.shared.SESSION {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let url = base.appendingPathComponent("watch_session.json")
            try? FileManager.default.removeItem(at: url)
        }
    }
}
