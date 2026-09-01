import Combine
import Foundation
import Shared

/// Shared view model for the card screen on both the phone and the watch.
///
/// It keeps two things apart on purpose:
///   - the snapshot, which changes when the network says so
///   - the rendered code, which changes with the clock alone
/// A rotating code advances on a timer with no network involved, which is what
/// lets the watch keep working out of range of the phone.
@MainActor
final class CardModel: ObservableObject {

    @Published private(set) var snapshot: CardSnapshot?
    @Published private(set) var code: RenderedCode?
    @Published private(set) var status: Status = .idle
    @Published private(set) var lastUpdated: Date?

    /// When the code on screen will next be re-derived. Display-only, for the
    /// status line's countdown - same contract as the watch model's.
    @Published private(set) var nextCodeRefreshAt: Date?

    enum Status: Equatable {
        case idle
        case loading
        case ready
        case offline(String)
        case needsSignIn
        case failed(String)
    }

    private(set) var client: OpenMultisportClient
    private var ticker: Timer?

    init(client: OpenMultisportClient) {
        self.client = client
        if let cached = client.cachedSnapshot() {
            apply(cached)
        }
    }

    deinit {
        ticker?.invalidate()
    }

    var isSignedIn: Bool { client.isSignedIn }

    var cardLocation: CardLocation { client.cardLocation }

    var isCardOnWatch: Bool { client.cardLocation == .watch }

    var canRevokeFromWatch: Bool { client.canRevokeAfterDisconnect() }

    func transferToWatch(watchDeviceId: String?) {
        client.transferToWatch(watchDeviceId: watchDeviceId)
        objectWillChange.send()
    }

    /// True once the card has been activated on some other device, which
    /// retires this phone and its watch together.
    var isDeviceSuperseded: Bool { client.isDeviceSuperseded }

    /// The device that took over, for telling the user what happened.
    var supersededByDeviceId: String? {
        client.readDeviceBinding().supersededByInstallationId
    }

    /// True when there is no usable code here and the card has to be claimed on
    /// this device - either the server has no virtual access registered at all,
    /// or it is registered to a device that isn't this one.
    var needsCardSetup: Bool {
        guard let snapshot else { return false }
        return client.cardNeedsSetup(snapshot: snapshot) || isDeviceSuperseded
    }

    /// True when the card is registered somewhere, just not here.
    var isRegisteredElsewhere: Bool {
        guard let snapshot else { return isDeviceSuperseded }
        return isDeviceSuperseded && !client.cardNeedsSetup(snapshot: snapshot)
    }

    func reclaimToPhone() {
        client.reclaimToPhone()
        objectWillChange.send()
    }

    func revokeFromWatch() {
        client.revokeFromWatch()
        objectWillChange.send()
    }

    /// The account the current snapshot belongs to, for anything stored per
    /// member rather than per install (the avatar). Nil until a card has loaded.
    var accountId: String? { snapshot?.member?.id ?? snapshot?.card.id }

    /// Marks the photo as awaiting verification without waiting for the server.
    ///
    /// The official app commits the photo locally and flips the status the
    /// instant the change is submitted, so the banner is correct offline and
    /// does not flicker back to Verified while the refresh is in flight.
    func markPhotoPendingVerification() {
        guard let snapshot else { return }
        apply(client.markPhotoPending(snapshot: snapshot))
    }

    func apply(_ snapshot: CardSnapshot) {
        // Settle the device binding before the view reads it, so a card that
        // now lives on another device blocks the code instead of showing a
        // stale QR. Every path in needs this - the cached snapshot applied at
        // init and after a provider switch, not only a fresh load.
        _ = client.reconcileDeviceBinding(snapshot: snapshot)
        self.snapshot = snapshot
        self.lastUpdated = Date(timeIntervalSince1970: Double(snapshot.generatedAtMillis) / 1000)
        self.code = client.renderCode(snapshot: snapshot)
        self.nextCodeRefreshAt = Date().addingTimeInterval(codeRefreshInterval)
        self.status = .ready
        startTicking()
    }

    /// How often a clock-derived code is redrawn.
    ///
    /// MultiSport's visit code can be regenerated every whole second, but the
    /// reader accepts a window and redrawing a QR once a second costs battery
    /// on both devices for no gain a human can perceive. Three seconds is what
    /// the official app uses, so a reader tuned to its cadence sees the same.
    static let liveCodeInterval: TimeInterval = 3

    /// True when the code is derived from the clock alone rather than counting
    /// down to an expiry, so a "new code in Ns" label would be meaningless.
    var isLiveCode: Bool {
        guard let credential = snapshot?.credential else { return false }
        if credential is CheckInCredentialMultisport { return true }
        if let rotating = credential as? CheckInCredentialRotating { return rotating.periodSeconds <= 2 }
        return false
    }

    /// Called when the app comes back to the front.
    ///
    /// Same reason as on the watch: a backgrounded app's run loop is stopped,
    /// so the ticker misses every fire while it is away and the code on screen
    /// is whatever it was when the app left. Redraw first, then start ticking
    /// again rather than trusting the old timer to pick up where it left off.
    func resume() {
        tick()
        startTicking()
    }

    func suspend() {
        ticker?.invalidate()
        ticker = nil
    }

    /// Recomputes the displayed code from the clock. No network, no I/O.
    func tick() {
        guard let snapshot else { return }
        code = client.renderCode(snapshot: snapshot)
        nextCodeRefreshAt = Date().addingTimeInterval(codeRefreshInterval)
    }

    func load(forceRefresh: Bool = false) async {
        guard client.isSignedIn else {
            status = .needsSignIn
            return
        }
        if snapshot == nil { status = .loading }

        // Kotlin suspend functions arrive in Swift as `async throws`; the only
        // thing they throw is cancellation, which is not an error to report.
        let result: SnapshotResult?
        if forceRefresh {
            result = try? await client.reloadSnapshot()
        } else {
            result = try? await client.loadSnapshot(maxAgeMillis: 5 * 60 * 1000)
        }
        guard let result else { return }

        if let fresh = result.snapshot {
            apply(fresh)
        } else if result.requiresSignIn {
            status = .needsSignIn
        } else if result.isOffline, snapshot != nil {
            status = .offline(result.failureMessage ?? "No connection")
        } else {
            status = .failed(result.failureMessage ?? "Could not load your card")
        }
    }

    func signIn(identifier: String, secret: String) async -> String? {
        status = .loading
        let result = try? await client.authenticate(
            identifier: identifier,
            secret: secret,
            deviceId: CoreEnvironment.deviceId
        )
        guard let result else {
            status = .needsSignIn
            return nil
        }
        guard result.isSuccess else {
            status = .needsSignIn
            return result.failureMessage ?? "Sign in failed"
        }
        await load(forceRefresh: true)
        return nil
    }

    func signOut() async {
        let providerId = client.providerId
        try? await client.signOut()
        // Match the official app: a signed-out install keeps no device identity
        // and no face. Drop the local device id (so the next login mints a fresh
        // one) and the cached avatar, phone- and watch-side.
        CoreEnvironment.clearDeviceId()
        AvatarStore.delete(for: providerId)
        WatchAvatar.Cache.delete(for: providerId)
        snapshot = nil
        code = nil
        status = .needsSignIn
    }

    /// Replaces the underlying client (e.g. after switching provider in Settings).
    func replaceClient(_ newClient: OpenMultisportClient) {
        ticker?.invalidate()
        ticker = nil
        client = newClient
        snapshot = nil
        code = nil
        if let cached = client.cachedSnapshot() {
            apply(cached)
        } else {
            status = client.isSignedIn ? .idle : .needsSignIn
        }
    }

    var codeRefreshInterval: TimeInterval { isLiveCode ? Self.liveCodeInterval : 1 }

    /// Ticks only while a code actually moves.
    ///
    /// Scheduled in `.common` mode on purpose: the default run loop mode stops
    /// firing while the card screen is being scrolled, which would freeze both
    /// the countdown and - for a code that is re-derived every second - the
    /// code itself.
    private func startTicking() {
        ticker?.invalidate()
        guard let code, code.secondsRemaining != nil else { return }
        let timer = Timer(timeInterval: codeRefreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }
}
