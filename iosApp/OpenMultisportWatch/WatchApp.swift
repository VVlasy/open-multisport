import Shared
import SwiftUI

@main
struct OpenMultisportWatchApp: App {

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
/// It deliberately does not talk to the network. Everything it shows came from
/// the phone, and the code itself is recomputed locally from the clock, so the
/// screen is correct at a turnstile in a basement with no signal.
@MainActor
final class WatchCardModel: ObservableObject {

    @Published private(set) var snapshot: CardSnapshot?
    @Published private(set) var code: RenderedCode?
    @Published private(set) var isPhoneReachable = false

    private let receiver = WatchConnectivityReceiver.shared
    private var ticker: Timer?

    var lastUpdated: Date? {
        snapshot.map { Date(timeIntervalSince1970: Double($0.generatedAtMillis) / 1000) }
    }

    /// True when the phone must be reachable to get a usable code.
    var needsPhone: Bool {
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
        receiver.onSnapshot = { [weak self] snapshot in
            self?.apply(snapshot)
        }
        receiver.activate()
        receiver.requestRefresh()
        startTicking()
    }

    func refresh() {
        receiver.requestRefresh()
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

    private func startTicking() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recompute() }
        }
    }
}
