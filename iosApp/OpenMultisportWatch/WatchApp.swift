import Shared
import SwiftUI

@main
struct OpenMultisportWatchApp: App {

    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @StateObject private var model = WatchCardModel()

    var body: some Scene {
        WindowGroup {
            WatchCardScreen()
                .environmentObject(model)
                .task { model.start() }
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
    @Published private(set) var isTransferred = false

    private let receiver = WatchConnectivityReceiver.shared
    private var ticker: Timer?

    var lastUpdated: Date? {
        snapshot.map { Date(timeIntervalSince1970: Double($0.generatedAtMillis) / 1000) }
    }

    /// True when the code is re-derived every whole second, which makes a
    /// seconds countdown meaningless - see `CardModel.codeRefreshesEverySecond`.
    var codeRefreshesEverySecond: Bool {
        guard let credential = snapshot?.credential else { return false }
        if credential is CheckInCredentialMultisport { return true }
        if let rotating = credential as? CheckInCredentialRotating { return rotating.periodSeconds <= 2 }
        return false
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
        isTransferred = receiver.isTransferred
        isRevoked = receiver.isRevoked

        receiver.onSnapshot = { [weak self] snapshot in
            self?.apply(snapshot)
        }
        receiver.onRevoke = { [weak self] in
            self?.isRevoked = true
            self?.isTransferred = false
        }
        receiver.activate()
        if !isTransferred {
            receiver.requestRefresh()
        }
        startTicking()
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
    }

    private func recompute() {
        guard let snapshot else { return }
        code = CheckInCodeEngine.shared.render(
            credential: snapshot.credential,
            nowMillis: Int64(Date().timeIntervalSince1970 * 1000),
            serverTime: false
        )
        isPhoneReachable = receiver.isPhoneReachable
    }

    /// Once a second, in `.common` mode so a scroll of the card screen does not
    /// stall it. docs/WATCH.md calls for exactly this: the watch advances the
    /// code from its own clock, and nothing else has to happen for it to work.
    private func startTicking() {
        ticker?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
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
