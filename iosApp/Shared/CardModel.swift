import UIKit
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

    /// The person's own cards - typed or scanned in, no account behind them.
    /// Loaded once from the Keychain and kept here; every change is written
    /// through. The watch does not get these yet - see the wallet screen.
    @Published private(set) var localCards: [LocalCard] = []

    /// The account cards signed in besides the one in use, each with the card
    /// it last showed. Several accounts live side by side, each in its own
    /// namespace; one at a time is live here - its client, its watch mirror,
    /// its alerts - and opening another card makes that one live.
    @Published private(set) var otherAccounts: [ProviderChoice] = []
    @Published private(set) var otherSnapshots: [ProviderChoice: CardSnapshot] = [:]
    private let localCardStore = CoreEnvironment.localCards()

    private(set) var client: OpenMultisportClient
    private var ticker: Timer?

    init(client: OpenMultisportClient) {
        self.client = client
        if let cached = client.cachedSnapshot() {
            apply(cached)
        }
        localCards = localCardStore.list()
        refreshOtherAccounts()
    }

    /// True once there is anything to show: a provider account, or a card of
    /// the person's own. Until then the welcome screen stands in for the wallet.
    var hasCards: Bool { isSignedIn || !otherAccounts.isEmpty || !localCards.isEmpty }

    /// Re-reads which other accounts are signed in, and their cards.
    func refreshOtherAccounts() {
        let active = CoreEnvironment.provider
        let others = CoreEnvironment.keepsAccountsApart
            ? ProviderChoice.allCases.filter { $0 != active && CoreEnvironment.isSignedIn($0) }
            : []
        otherAccounts = others
        otherSnapshots = Dictionary(uniqueKeysWithValues: others.compactMap { type in
            CoreEnvironment.storedSnapshot(for: type).map { (type, $0) }
        })
    }

    /// Makes another account card the live one: its client, its code, its
    /// watch mirror. The one that was live stays signed in, in its own
    /// namespace, and is a tile in the wallet like any other.
    func activate(_ provider: ProviderChoice) {
        guard provider != CoreEnvironment.provider else { return }
        // A signed-in account still in the old shared layout would be moved
        // under the other type by its client: keep it where it is.
        guard CoreEnvironment.keepsAccountsApart || !isSignedIn else { return }
        CoreEnvironment.provider = provider
        replaceClient(CoreEnvironment.rebuildClient())
        Task { await load() }
    }

    func saveLocalCard(_ card: LocalCard) {
        localCardStore.save(card: card)
        localCards = localCardStore.list()
    }

    func deleteLocalCard(id: String) {
        localCardStore.delete(id: id)
        localCards = localCardStore.list()
    }

    deinit {
        ticker?.invalidate()
        failedVisitPoller?.invalidate()
    }

    var isSignedIn: Bool { client.isSignedIn }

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

    /// True when the server has the card registered to no device at all.
    ///
    /// Distinct from [isRegisteredElsewhere], and the setup flow reads very
    /// differently in the two: activating a card that is registered nowhere
    /// takes nothing away from anybody, so none of the warnings about the
    /// official app losing its QR apply.
    var isCardUnregistered: Bool {
        guard let snapshot else { return false }
        return client.cardNeedsSetup(snapshot: snapshot)
    }

    /// True while the server has said something unfinished about the photo -
    /// pending, re-verification, or rejected. The watch refuses to draw a code
    /// in any of these.
    var isPhotoUnvalidated: Bool {
        switch snapshot?.photoVerificationStatus?.name {
        case "REJECTED", "UNVERIFIED", "REVERIFICATION": return true
        default: return false
        }
    }

    /// True when the server turned the card's photo down.
    ///
    /// The code still renders - nothing about the credential changed - but a
    /// reader compares the face on the card to the person holding it, and this
    /// card has no face it will accept. Withheld until there is a replacement
    /// photo, which need only be *submitted*: waiting on approval is the normal
    /// state after any photo change, and the card works throughout it.
    ///
    /// Matched on the Kotlin enum's `name`, as everything else here is.
    var isPhotoRejected: Bool {
        snapshot?.photoVerificationStatus?.name == "REJECTED"
    }

    /// True when the card is registered somewhere, just not here.
    var isRegisteredElsewhere: Bool {
        guard let snapshot else { return isDeviceSuperseded }
        return isDeviceSuperseded && !client.cardNeedsSetup(snapshot: snapshot)
    }

    /// The account the current snapshot belongs to, for anything stored per
    /// member rather than per install (the avatar). Nil until a card has loaded.
    var accountId: String? { snapshot?.member?.id ?? snapshot?.card.id }

    /// Marks the photo as awaiting verification without waiting for the server.
    ///
    /// The official app commits the photo locally and flips the status the
    /// instant the change is submitted, so the banner is correct offline and
    /// does not flicker back to Verified while the refresh is in flight.
    /// Re-reads the photo status when a visit could just have resolved it.
    ///
    /// Called as the card screen goes away, which is the moment after a reader
    /// has scanned the code - the same hook the official app has, and the
    /// reason it stops warning about a photo that has since been checked at a
    /// desk. Silent and cheap: one GET, and nothing happens unless the answer
    /// actually changed.
    func refreshPhotoStatusIfUnresolved() async {
        guard let updated = try? await client.refreshPhotoStatusIfUnresolved() else { return }
        apply(updated)
    }

    func markPhotoPendingVerification() {
        guard let snapshot else { return }
        apply(client.markPhotoPending(snapshot: snapshot))
    }

    // MARK: - Photo status override

    /// The developer override of the photo status, by the Kotlin enum's name,
    /// or nil when the server's answer stands.
    var photoStatusOverrideName: String? { client.photoStatusOverrideName }

    /// Forces the photo status every screen and the watch see; nil lifts it.
    /// The snapshot is re-read through the override and re-applied, so the
    /// notice, the gates and the next watch sync all change together.
    func setPhotoStatusOverride(name: String?) {
        if let updated = client.setPhotoStatusOverrideNamed(name: name) {
            apply(updated)
        }
        objectWillChange.send()
    }

    // MARK: - Refused visits

    /// A check-in a reader has just turned away, in the operator's words. Set
    /// by the poll below and cleared when the person dismisses it.
    @Published private(set) var failedVisit: FailedVisit?

    private var failedVisitPoller: Timer?
    private var isCheckingFailedVisit = false
    /// The poll runs only while the card screen is in front.
    private var isCardScreenVisible = false

    /// The official app's `FailedVisitCallLoop` runs for exactly as long as its
    /// code page is open, asks every three seconds, and stops at the first
    /// answer - which it then draws in place of the code. Ours keeps the same
    /// cadence and stop rule but shows the answer as a dialog and leaves the
    /// code alone: a code that vanished would leave nothing to try again with
    /// at the desk.
    func cardScreenAppeared() {
        isCardScreenVisible = true
        startFailedVisitPolling()
    }

    func cardScreenDisappeared() {
        isCardScreenVisible = false
        stopFailedVisitPolling()
    }

    func dismissFailedVisit() {
        failedVisit = nil
    }

    private func startFailedVisitPolling() {
        stopFailedVisitPolling()
        guard isCardScreenVisible, isSignedIn else { return }
        let interval = TimeInterval(OpenMultisportClient.companion.FAILED_VISIT_POLL_MILLIS) / 1000
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkFailedVisit() }
        }
        RunLoop.main.add(timer, forMode: .common)
        failedVisitPoller = timer
    }

    private func stopFailedVisitPolling() {
        failedVisitPoller?.invalidate()
        failedVisitPoller = nil
    }

    private func checkFailedVisit() async {
        // Only while there is a code here a reader could have refused, and
        // never two requests in flight at once.
        guard !isCheckingFailedVisit, failedVisit == nil, code != nil,
              !needsCardSetup, !isDeviceSuperseded else { return }
        isCheckingFailedVisit = true
        defer { isCheckingFailedVisit = false }
        guard let refused = try? await client.fetchFailedVisit() else { return }
        failedVisit = refused
        stopFailedVisitPolling()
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
        if credential is CheckInCredentialMaxFitness { return true }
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
        startForegroundRefresh()
        startFailedVisitPolling()
    }

    func suspend() {
        ticker?.invalidate()
        ticker = nil
        foregroundRefresher?.invalidate()
        foregroundRefresher = nil
        stopFailedVisitPolling()
    }

    /// How often a foregrounded app re-asks the server on its own. Five
    /// minutes: enough that a photo approved at reception or a card revoked by
    /// an id mismatch shows up without anyone pulling to refresh, and gentle
    /// enough that a phone sitting on the card screen all day is not hammering
    /// the API. The interval is the trade, not the mechanism.
    private static let foregroundRefreshInterval: TimeInterval = 5 * 60

    private var foregroundRefresher: Timer?

    /// The turnstile problem in reverse: the code refreshes itself every
    /// second from the clock, but the FACTS behind it - photo status, whether
    /// this device is still the registered one - only change server-side, and
    /// until now only a manual refresh or a relaunch would notice. A signed-in
    /// app in the foreground now re-checks on a timer; each pass runs the same
    /// full load a pull-to-refresh does, so a revocation or a photo verdict
    /// surfaces within minutes on its own.
    private func startForegroundRefresh() {
        foregroundRefresher?.invalidate()
        foregroundRefresher = Timer.scheduledTimer(
            withTimeInterval: Self.foregroundRefreshInterval, repeats: true
        ) { [weak self] _ in
            guard let self, self.isSignedIn else { return }
            Task { await self.load(forceRefresh: true) }
        }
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
        let generation = loadGeneration
        let result: SnapshotResult?
        if forceRefresh {
            result = try? await client.reloadSnapshot()
        } else {
            result = try? await client.loadSnapshot(maxAgeMillis: 5 * 60 * 1000)
        }
        guard let result, generation == loadGeneration else { return }

        if let fresh = result.snapshot {
            apply(fresh)
            await adoptMemberPhoto()
        } else if result.requiresSignIn {
            status = .needsSignIn
        } else if result.isOffline, snapshot != nil {
            status = .offline(result.failureMessage ?? L("No connection"))
        } else {
            status = .failed(result.failureMessage ?? L("Could not load your card"))
        }
    }

    func signIn(identifier: String, secret: String) async -> String? {
        status = .loading

        // The App Review door. These exact credentials switch the app onto its
        // own Demo backend before authenticating, so a reviewer needs no real
        // account and no SMS - and the demo, unlike developer mode, is dressed
        // to look like production while they are in it.
        if CoreEnvironment.isReviewLogin(email: identifier, password: secret) {
            CoreEnvironment.provider = .multisport
            CoreEnvironment.setBackend(.demo, for: .multisport)
            CoreEnvironment.isReviewMode = true
            replaceClient(CoreEnvironment.rebuildClient())
            DemoBackend.shared.reset()
        } else if CoreEnvironment.isReviewMode {
            // A normal sign-in after a review session takes the app back to the
            // real backend, so a shared simulator is not stuck in demo.
            CoreEnvironment.isReviewMode = false
            CoreEnvironment.setBackend(.live, for: .multisport)
            replaceClient(CoreEnvironment.rebuildClient())
        }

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

    /// Registers this device with the backend's notifications, touching no
    /// consent.
    ///
    /// This used to try to turn system notifications on while leaving marketing
    /// alone - which is the one shape the official app never sends, and which a
    /// capture showed the server answering with a 500. The app sends
    /// `(null, null)` here: the device token and the language, and each consent
    /// left exactly as the account holds it. Consents change from the Settings
    /// switches, which send both together, as the app's own settings screen
    /// does. Fire-and-forget on purpose - a registration that fails costs
    /// nothing the member can see.
    func registerForNotifications() async {
        _ = try? await client.registerNotificationDevice()
    }

    /// Run just before the session is torn down.
    ///
    /// The iOS app points this at the watch link, so every way out of an
    /// account tells the wrist - the Settings button, the "card is elsewhere"
    /// sheet, and backing out of setup all end up here. Nil on the watch, which
    /// has no one to tell.
    var willSignOut: (() -> Void)?

    /// Once-per-run UI flags. On the model rather than in view `@State`,
    /// because the language switch rebuilds the view tree by identity - and
    /// flags that die with the tree meant every switch re-announced the
    /// "card is elsewhere" sheet and re-offered setup.
    var hasAnnouncedElsewhere = false
    var hasOfferedSetup = false

    /// Bumped whenever the session or client changes, so a load that started
    /// under the old one cannot apply its result to the new.
    private var loadGeneration = 0

    func signOut() async {
        willSignOut?()
        if CoreEnvironment.isReviewMode {
            CoreEnvironment.isReviewMode = false
            CoreEnvironment.setBackend(.live, for: .multisport)
        }
        // A load still in flight belongs to the session being torn down;
        // bumping the generation makes its result land in the bin instead of
        // republishing a card the account no longer has.
        loadGeneration += 1
        // And the once-per-run flags reset: they answer "has THIS account been
        // told", and the next account has not.
        hasAnnouncedElsewhere = false
        hasOfferedSetup = false
        let providerId = client.providerId
        try? await client.signOut()
        // Match the official app: a signed-out install keeps no device identity
        // and no face. Drop the local device id (so the next login mints a fresh
        // one) and the cached avatar, phone- and watch-side. The device id is
        // MultiSport's - the installation it registers the card to - so it goes
        // only with a MultiSport account; another service signing out must not
        // knock MultiSport's card off this phone.
        if CoreEnvironment.provider == .multisport {
            CoreEnvironment.clearDeviceId()
        }
        AvatarStore.delete(for: providerId)
        WatchAvatar.Cache.delete(for: providerId)

        // And rebuild around the new id. The client is told which installation
        // is *this* one when it is constructed, so a client left over from
        // before the sign-out still answers with the id that was just thrown
        // away: card setup would then claim the card onto the new id, the
        // client would compare the server's answer against the old one, and the
        // app would report the card as being on another device until the next
        // launch happened to build a client that agreed with itself.
        replaceClient(CoreEnvironment.rebuildClient())
        status = .needsSignIn
        // Another account still signed in takes over as the live one.
        if let next = otherAccounts.first {
            activate(next)
        }
    }

    /// Replaces the underlying client (e.g. after switching provider in Settings).
    /// Bumped when the stored face changes, so what shows it draws again.
    @Published private(set) var avatarRevision = 0
    /// True when the stored face is a photo the service's staff have yet to
    /// approve; what shows it marks it so.
    @Published private(set) var memberPhotoAwaitingApproval = false
    /// Which inline photo was last stored, so the same one is not decoded and
    /// written again on every refresh.
    private var memberPhotoSignature: Int?

    /// A service that sends the member's photo with the profile, rather than
    /// a link to it, has it kept as the card's stored face - the same file a
    /// photo set by hand goes in. Does nothing for every other service.
    private func adoptMemberPhoto() async {
        let source = client
        guard let base64 = try? await source.memberPhotoBase64(), source === client else { return }
        let waiting = (try? await source.isMemberPhotoAwaitingApproval())?.boolValue ?? false
        guard source === client else { return }
        if memberPhotoAwaitingApproval != waiting { memberPhotoAwaitingApproval = waiting }
        let signature = base64.hashValue
        guard signature != memberPhotoSignature,
              let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              let image = UIImage(data: data) else { return }
        memberPhotoSignature = signature
        AvatarStore.save(image, for: client.providerId, account: accountId)
        avatarRevision += 1
    }

    func replaceClient(_ newClient: OpenMultisportClient) {
        ticker?.invalidate()
        ticker = nil
        memberPhotoSignature = nil
        memberPhotoAwaitingApproval = false
        loadGeneration += 1
        hasAnnouncedElsewhere = false
        hasOfferedSetup = false
        client = newClient
        snapshot = nil
        code = nil
        if let cached = client.cachedSnapshot() {
            apply(cached)
        } else {
            status = client.isSignedIn ? .idle : .needsSignIn
        }
        refreshOtherAccounts()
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
