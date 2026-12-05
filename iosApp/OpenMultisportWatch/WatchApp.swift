import Shared
import SwiftUI
import WidgetKit
import UIKit

@main
struct OpenMultisportWatchApp: App {

    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @StateObject private var model = WatchCardModel()
    @Environment(\.scenePhase) private var scenePhase
    /// Bumped by the receiver when the phone's language arrives; the tree is
    /// rebuilt so already-resolved strings pick the new one up.
    @AppStorage("languageRevision") private var languageRevision = 0

    init() { Localization.apply() }

    var body: some Scene {
        WindowGroup {
            WatchCardScreen()
                .environmentObject(model)
                .environment(\.locale, Localization.locale)
                .id(languageRevision)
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
    /// True once the phone has signed out. Distinct from revoked: there is no
    /// account, so there is nothing to keep and nothing to explain.
    @Published private(set) var isSignedOut = false
    /// True when the revoke said the card had been activated on another device.
    @Published private(set) var isRevokedForCardElsewhere = false
    /// True when the revoke said the card is not set up on any device yet.
    @Published private(set) var isRevokedForNotSetUp = false

    /// The revoke notice is a one-time message, not a permanent state of the
    /// screen: once the wearer has read it there is nothing to do on the watch,
    /// so let them put it away and see the ordinary empty state.
    @Published private(set) var isRevokeAcknowledged = false
    @Published private(set) var isSessionReady = false
    @Published private(set) var isTransferred = false

    /// The holder photo the phone sent, kept on disk so it is on screen at
    /// launch with no phone in range.
    @Published private(set) var avatar: UIImage?
    @Published private(set) var cardArt: UIImage?

    /// When the code on screen will next be re-derived. Display-only: the
    /// status line counts down to it, which is honest feedback that the code
    /// is alive without ticking the whole model once a second.
    @Published private(set) var nextCodeRefreshAt: Date?

    private let receiver = WatchConnectivityReceiver.shared
    private var ticker: Timer?
    private var graceTimer: Timer?

    /// What to say about the photo, or nil when there is nothing to say.
    ///
    /// Only the unhappy cases get words: at a desk the photo is either accepted
    /// or it is a conversation, and a "verified" line every time would train
    /// people to stop reading it.
    var photoWarning: String? {
        // Nothing when the banner over the code is already saying it, which it
        // is whenever the photo is the reason the code is withheld. Twice on
        // one small screen reads as two problems.
        if isPhotoUnvalidated, !isRevoked, !isCardElsewhere { return nil }
        switch snapshot?.photoVerificationStatus?.name {
        case "REJECTED": return L("Photo rejected — fix it on your iPhone")
        case "UNVERIFIED", "REVERIFICATION": return L("Photo awaiting verification")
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
        // A revoked card is never shown, acknowledged or not. Dismissing the
        // notice means "I have read this", not "give it back" - and the code
        // is the one thing revocation exists to withdraw.
        if isRevoked { return false }
        // Belt to the sign-out's braces. The model clears the snapshot when a
        // sign-out lands, but a snapshot can arrive in the same breath as the
        // custody that should have cleared it - and for that window this is
        // what keeps a signed-out wrist from flashing a code.
        if isSignedOut { return false }
        // Checked before the transfer shortcut: a card registered to some other
        // device is refused at the reader no matter who holds it, and holding
        // it is exactly the case where nobody else is around to say so.
        if isCardElsewhere { return false }
        // Stricter than the phone, deliberately. A rejected photo is withheld
        // in both places, but a photo still *awaiting* validation is only
        // withheld here: on a phone the holder can show the reader a face, a
        // document, the official app - a wrist at a turnstile has none of that,
        // and a code the desk then queries is worse than no code at all.
        if isPhotoUnvalidated { return false }
        // A transferred watch holds the id and could mint codes for ever; the
        // lease is what makes it stop and ask whether the registration is
        // still its own. See `WatchLease` in the shared core.
        if isTransferred { return isLeaseValid }
        if phonePresence == .present { return true }
        // Still checking. Entitled to keep the code only when the phone was
        // not known to be away: a wake from "away" showed the code under the
        // "searching for your iPhone" spinner - with the phone in airplane
        // mode in the next room - and that is a code nobody could vouch for.
        return phonePresence == .checking && !isPhoneUncertain
    }

    /// True while the server has said something unfinished about the photo.
    ///
    /// Only the three states it actually reports count. A provider that says
    /// nothing about photos, or says UNKNOWN, is not evidence of a problem, and
    /// blanking the code on an absent answer would take the card away from
    /// every backend that has no such concept.
    var isPhotoUnvalidated: Bool {
        switch snapshot?.photoVerificationStatus?.name {
        case "REJECTED", "UNVERIFIED", "REVERIFICATION": return true
        default: return false
        }
    }

    /// Rejected specifically - the half of [isPhotoUnvalidated] that needs
    /// doing something about rather than waiting out.
    var isPhotoRejected: Bool {
        snapshot?.photoVerificationStatus?.name == "REJECTED"
    }

    /// True when this watch's own refresh found the card registered to a
    /// different device than the one it holds.
    ///
    /// A transferred watch is independent by design, which cuts both ways: no
    /// phone means nothing to send it a revoke, so without this it would go on
    /// drawing codes from a retired identity indefinitely - codes the reader
    /// rejects, with nothing on screen admitting it.
    @Published private(set) var isCardElsewhere = false

    /// Whether the 48-hour lease on a transferred card is still running:
    /// someone - the phone, or this watch against the server - confirmed the
    /// registration within the window. Re-read on every tick, since it
    /// expires on its own. True for a mirror, which has no lease.
    @Published private(set) var isLeaseValid = true

    /// When the lease runs out. Nil for a mirror.
    @Published private(set) var leaseExpiresAt: Date?

    /// The card is this watch's, but nobody has confirmed that for 48 hours.
    var isLeaseExpired: Bool { isTransferred && !isLeaseValid }

    /// Drives the refresh glyph's spin.
    ///
    /// Held for at least one full turn even when the work finishes instantly -
    /// a glyph that twitches and stops reads as a failure, and the mirror-mode
    /// refresh is fire-and-forget anyway, so there is no completion to wait for
    /// and nothing honest to report beyond "asked".
    @Published private(set) var isRefreshing = false
    /// The phone's developer mode, as last sent: the gate for the wrist's
    /// own diagnostics page.
    @Published private(set) var isDeveloper = WatchDeveloper.isOn
    /// The developer page's last look at the server, in a sentence.
    @Published private(set) var serverTest: String?

    /// Once per run, and on the model so the language-switch rebuild (the
    /// tree is keyed on the language revision) cannot re-present the sheet.
    var hasAnnouncedUnavailable = false
    private var refreshStartedAt: Date?
    static let minimumSpin: TimeInterval = 0.8

    var unavailableTitle: String {
        // The state the guard exists for gets its own words: without this, the
        // signed-out window bannered "Card is available on iPhone" and advised
        // transferring a card that no account holds.
        if isSignedOut { return L("Signed out") }
        // The same words the phone uses for the same fact. "Card removed" reads
        // as something this watch did wrong; the card was activated elsewhere,
        // and the phone is just as dark as the wrist is.
        if isRevoked {
            if isRevokedForCardElsewhere { return L("Card is on another device") }
            if isRevokedForNotSetUp { return L("Card not set up yet") }
            return L("Card removed")
        }
        if isCardElsewhere { return L("Card is on another device") }
        if isLeaseExpired { return L("Confirm the card") }
        // The phone being out of reach outranks the photo states: a
        // disconnected wrist showed "Pending photo validation" over a blurred
        // code, which reads as "almost usable" when the honest answer is that
        // the iPhone is not here. Photo wording waits for the phone to be.
        if !isTransferred, phonePresence == .away { return L("iPhone not nearby") }
        if isPhotoRejected { return L("Photo rejected") }
        if isPhotoUnvalidated { return L("Pending photo validation") }
        return L("Card is available on iPhone")
    }

    var unavailableDetail: String {
        if isSignedOut {
            return L("Signed out. Sign in on your iPhone to use your card here.")
        }
        if isRevoked {
            if isRevokedForCardElsewhere {
                return L("The card was activated on a different device, so this watch and your iPhone are both the old one. Set it up again on your iPhone.")
            }
            if isRevokedForNotSetUp {
                return L("The card is not set up on any device yet. Finish setting it up on your iPhone and it comes back here.")
            }
            return L("This card is no longer active on this watch. Send it from your iPhone to use it here again.")
        }
        if isCardElsewhere {
            return L("The card was activated on a different device, so a code from this watch would be refused. Set it up again from your iPhone.")
        }
        if isLeaseExpired {
            return L("Nothing has confirmed for 48 hours that this card is still yours. Bring your iPhone nearby, or refresh here with an internet connection, and the code comes back.")
        }
        if !isTransferred, phonePresence == .away {
            return L("Only available when your iPhone is nearby. Transfer the card to this watch to use it on its own.")
        }
        if isPhotoRejected {
            return L("The photo on your card was turned down. Change it on your iPhone, and the code comes back here as soon as the new one is in.")
        }
        if isPhotoUnvalidated {
            return L("Your photo has not been checked yet. Use the card on your iPhone until it has been.")
        }
        return L("Only available when your iPhone is nearby. Transfer the card to this watch to use it on its own.")
    }

    /// Red for the states needing action; yellow for the ones that resolve on
    /// their own - a phone that is merely elsewhere, a photo merely waiting.
    var unavailableIsSerious: Bool { isRevoked || isCardElsewhere || isPhotoRejected || isSignedOut }

    /// The mirror's phone is settled-away and nothing graver is going on: the
    /// state that draws the phone-gone slot instead of a blurred code.
    var isPhoneAwayState: Bool {
        !isTransferred && phonePresence == .away && !unavailableIsSerious
    }

    /// Whether the phone is around, with a deliberate hesitation in the middle.
    ///
    /// `WCSession.isReachable` is false for the first beat after the app wakes,
    /// because the session re-establishes a moment behind the view appearing.
    /// Reading it strictly meant one frame of "your card is on your phone" on
    /// every single wrist raise. The code was valid two seconds ago, so the
    /// watch keeps showing it and waits before contradicting itself.
    enum PhonePresence { case present, checking, away }

    @Published private(set) var phonePresence: PhonePresence = .checking


    /// Long enough to cover a wake, short enough that walking away from the
    /// phone is noticed while you are still looking at the watch.
    private static let reachabilityGrace: TimeInterval = 3

    /// True once the doubt has lasted long enough to be worth admitting to.
    @Published private(set) var isPhoneUncertain = false

    /// Show the spinner only where the code could actually be withheld. A
    /// transferred watch holds the card outright, so it never waits on anyone.
    var isConfirmingPhone: Bool { !isTransferred && isPhoneUncertain }

    /// The spinner deliberately lags the grace period rather than starting with
    /// it. A wrist raise re-establishes reachability a beat late, so a spinner
    /// shown the instant we are unsure would appear on nearly every raise -
    /// which is the flashing complaint again, in a new costume. Below this the
    /// code simply stays on screen, because it was valid a second ago.
    private static let spinnerDelay: TimeInterval = 1.2

    private var spinnerTimer: Timer?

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
        // Custody before the card, not after. `apply` runs the device-binding
        // check, and that check only compares while transferred - so applying
        // first, with the flags still at their defaults, made it take the
        // "adopt whatever you are handed" path every single launch. The
        // detection was dead on arrival for the one case it exists to catch:
        // an independent watch whose card has moved on without it.
        isTransferred = receiver.isTransferred
        isRevoked = receiver.isRevoked
        isRevokeAcknowledged = receiver.isRevokeAcknowledged
        // The whole custody hand, not most of it: launching without the
        // sign-out flag let a snapshot cached during a signed-out spell put a
        // scannable code on a signed-out wrist until the first syncCustody.
        isSignedOut = receiver.isSignedOut
        isRevokedForCardElsewhere = receiver.isRevokedForCardElsewhere
        isRevokedForNotSetUp = receiver.isRevokedForNotSetUp

        // Images before the snapshot, because applying the snapshot publishes
        // the card face - and it publishes whatever art is in memory at that
        // moment. Loading the art second meant every launch handed the
        // complication a face with no art, which `SharedCardFace.write` takes
        // as "there is none" and deletes the shared copy. The widget then fell
        // back to its placeholder and stayed there: the art loaded a line
        // later, but nothing published it again until the phone next pushed.
        if let cachedAvatar = receiver.cachedAvatar() {
            avatar = WatchAvatar.decode(cachedAvatar)
        }
        if let cachedArt = receiver.cachedCardArt() {
            cardArt = WatchAvatar.decode(cachedArt)
        }
        if let cached = receiver.cachedSnapshot() {
            apply(cached, source: .cache)
        }

        receiver.onSnapshot = { [weak self] snapshot in
            self?.apply(snapshot, source: .phone)
        }
        // Reachability must not depend on the ticker: it decides whether the
        // code may be shown at all, and a stalled ticker would freeze it.
        receiver.onDeveloperChange = { [weak self] on in
            self?.isDeveloper = on
        }
        receiver.onReachabilityChange = { [weak self] reachable, ready in
            guard let self else { return }
            self.isPhoneReachable = reachable
            self.isSessionReady = ready
            self.updatePresence()
        }
        receiver.onAvatar = { [weak self] data in
            self?.avatar = WatchAvatar.decode(data)
        }
        receiver.onCardArt = { [weak self] data in
            self?.cardArt = WatchAvatar.decode(data)
            self?.publishCardFace()
        }
        receiver.onCardIdentityChanged = { [weak self] in
            guard let self else { return }
            avatar = receiver.cachedAvatar().flatMap(WatchAvatar.decode)
            cardArt = receiver.cachedCardArt().flatMap(WatchAvatar.decode)
            publishCardFace()
        }
        receiver.onCustodyChange = { [weak self] in
            self?.syncCustody()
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
        // A custody change can land while the app is suspended; the callbacks
        // only cover changes made while it is awake, so a wake re-reads.
        syncCustody()
        resumePresence()
        recompute()
        startTicking()
        receiver.sendCheckIn()
        WatchAppDelegate.scheduleCheckIn()
        if !isTransferred {
            receiver.requestRefresh()
        }
    }

    /// Pulls every custody flag from the receiver at once.
    ///
    /// This is the only place the model's custody comes from after `start()`.
    /// It replaced a pair of per-direction callbacks whose fatal flaw was the
    /// missing one: a transfer arriving while the app was open flipped the
    /// receiver but never the model - and since the phone now requires the
    /// watch app to be open for a transfer, "while the app is open" was every
    /// single time. The watch carried on as a mirror and hid the code the
    /// moment the phone left.
    private func syncCustody() {
        let becameRevoked = receiver.isRevoked && !isRevoked
        isTransferred = receiver.isTransferred
        isRevoked = receiver.isRevoked
        isRevokeAcknowledged = receiver.isRevokeAcknowledged
        isSignedOut = receiver.isSignedOut
        isRevokedForCardElsewhere = receiver.isRevokedForCardElsewhere
        isRevokedForNotSetUp = receiver.isRevokedForNotSetUp

        if isSignedOut {
            // Nothing survives a sign-out. The receiver has already deleted the
            // files; this drops what is still in memory, or the screen would go
            // on drawing the last account's face and its photo status from a
            // snapshot that no longer exists on disk.
            snapshot = nil
            code = nil
            avatar = nil
            cardArt = nil
            isCardElsewhere = false
            SharedCardFace.clear()
            WidgetCenter.shared.reloadAllTimelines()
        }

        if becameRevoked {
            // The card is kept, not dropped. `canShowCode` already refuses to
            // draw one while revoked, and erasing it left a bare error screen
            // where every other unavailable state shows the card behind a blur.
            isCardElsewhere = false
        }
        // A reclaim or a revoke rewrites the cached card without its id; a
        // transfer or an attestation moves the lease. Re-read both.
        if let cached = receiver.cachedSnapshot() { snapshot = cached }
        refreshLease()
        // `canShowCode` and the spinner both hang off custody.
        updatePresence()
    }

    /// Moves the presence state, never straight from `present` to `away`.
    ///
    /// Reachable is believed at once - there is nothing to lose by showing the
    /// code sooner. Unreachable is put on probation for `reachabilityGrace`,
    /// and only becomes `away` if it is still true when that expires. A state
    /// that is already `away` stays there, so waking next to no phone does not
    /// flash the code either: neither direction gets contradicted without
    /// evidence.
    private func updatePresence() {
        if isPhoneReachable {
            graceTimer?.invalidate()
            graceTimer = nil
            setPresence(.present)
            return
        }
        // No early return for an unactivated session. It used to sit in
        // `checking` indefinitely when the session never came up - and
        // `checking` shows the code, so a watch whose session failed would
        // display one forever with a spinner over it and never admit the phone
        // was unreachable. Not knowing has to resolve to "not available" like
        // any other failure to confirm; if the session does activate and the
        // phone is there, reachability flips it straight back.
        guard phonePresence != .away else { return }
        // Already counting down: let it finish. Restarting the clock on every
        // poll would mean the grace never expires and the notice never appears.
        guard graceTimer == nil else { return }

        setPresence(.checking)
        let timer = Timer(timeInterval: Self.reachabilityGrace, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.graceTimer = nil
                guard !self.receiver.isPhoneReachableNow else { return }
                self.setPresence(.away)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        graceTimer = timer
    }

    /// Re-decides the phone's presence on waking, rather than carrying the last
    /// verdict onto the screen.
    ///
    /// `away` is sticky while the app runs, which is right - it stops the code
    /// flashing up next to no phone. Across a sleep it is wrong: the phone may
    /// well be back, and showing the warning before asking means a wrist raise
    /// that would have been fine greets you with a warning. So a wake always
    /// re-checks, and while it does the spinner stands in - immediately if we
    /// last knew the phone was gone, because there is no code we are entitled
    /// to show while the answer is unknown.
    private func resumePresence() {
        isPhoneReachable = receiver.isPhoneReachableNow
        isSessionReady = receiver.isSessionReadyNow

        if isPhoneReachable {
            setPresence(.present)
            return
        }

        let wasAway = phonePresence == .away
        graceTimer?.invalidate()
        graceTimer = nil
        phonePresence = .checking
        if wasAway {
            spinnerTimer?.invalidate()
            spinnerTimer = nil
            isPhoneUncertain = true
        }
        updatePresence()
    }

    /// Moves the state and arms or cancels the spinner with it, so the two
    /// cannot drift apart.
    private func setPresence(_ next: PhonePresence) {
        phonePresence = next

        guard next == .checking else {
            spinnerTimer?.invalidate()
            spinnerTimer = nil
            isPhoneUncertain = false
            return
        }
        guard spinnerTimer == nil, !isPhoneUncertain else { return }
        let timer = Timer(timeInterval: Self.spinnerDelay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.spinnerTimer = nil
                if self.phonePresence == .checking { self.isPhoneUncertain = true }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        spinnerTimer = timer
    }

    /// Nothing worth drawing while the screen is off.
    func suspend() {
        ticker?.invalidate()
        ticker = nil
        // The presence state is kept: whatever was true when the screen went
        // dark is the best guess for when it comes back.
        graceTimer?.invalidate()
        graceTimer = nil
        spinnerTimer?.invalidate()
        spinnerTimer = nil
    }

    func acknowledgeRevoke() {
        isRevokeAcknowledged = true
        receiver.acknowledgeRevoke()
    }

    func refresh() {
        isPhoneReachable = receiver.isPhoneReachableNow
        isSessionReady = receiver.isSessionReadyNow
        updatePresence()

        refreshStartedAt = Date()
        isRefreshing = true

        if isTransferred {
            Task {
                await refreshFromAPI()
                endRefreshIndication()
            }
        } else {
            receiver.requestRefresh()
            endRefreshIndication()
        }
    }

    private func endRefreshIndication() {
        let elapsed = Date().timeIntervalSince(refreshStartedAt ?? Date())
        let remaining = max(0, Self.minimumSpin - elapsed)
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
            self?.isRefreshing = false
        }
    }

    /// The developer's own look at the server: the request a refresh makes,
    /// timed, with the answer in a sentence - and applied, when it is a card.
    func testServer() {
        // A mirror asks the iPhone, not the server: with the card on the
        // phone this watch has no session of its own to ask with.
        guard isTransferred else {
            serverTest = "Card is on the iPhone, so this watch asks the iPhone rather than the server. Asked it for a fresh card now; the code page shows the answer."
            receiver.requestRefresh()
            return
        }
        serverTest = "Testing…"
        Task {
            let started = Date()
            func elapsed() -> Int { Int(Date().timeIntervalSince(started) * 1000) }
            guard let credsJson = receiver.storedCredentials(), let client = makeWatchClient(credentialsJson: credsJson) else {
                serverTest = "No credentials on this watch although the card is here: the hand-off did not carry them. Return the card and hand it over again."
                return
            }
            do {
                let result = try await client.reloadSnapshot()
                if let snapshot = result.snapshot {
                    apply(snapshot, source: .api)
                    serverTest = "OK in \(elapsed()) ms · card \(snapshot.card.displayNumber ?? "?") · \(snapshot.card.status.name)"
                } else {
                    // The reason, not the object: an instant refusal is the
                    // client finding no usable session, which is a different
                    // problem from the server saying no.
                    serverTest = "Refused after \(elapsed()) ms: \(result.failureReason?.name ?? "unknown") · \(result.failureMessage ?? "no message")"
                        + (result.requiresSignIn ? " — no session on this watch. Return the card and hand it over again; the hand-off now carries one." : "")
                }
            } catch {
                serverTest = "Failed after \(elapsed()) ms: \(error.localizedDescription)"
            }
        }
    }

    private func refreshFromAPI() async {
        guard let credsJson = receiver.storedCredentials() else { return }
        guard let client = makeWatchClient(credentialsJson: credsJson) else { return }
        let result = try? await client.reloadSnapshot()
        if let snapshot = result?.snapshot {
            apply(snapshot, source: .api)
        }
    }

    private func makeWatchClient(credentialsJson: String) -> OpenMultisportClient? {
        // The region the phone sent with the transfer, not a hardcoded one:
        // an independent watch outside that country would otherwise call the
        // wrong API on every refresh.
        let endpoints = MultisportEndpoints.companion.forCountry(code: receiver.storedRegion())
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
            clock: SystemClock.shared,
            // The watch never mints an install id of its own: it renders the
            // credential the phone hands it, and the phone has already decided
            // whether that credential is this pair's to show.
            identityMode: .theCopy, // COPY, as Kotlin/Native exports it
            deviceInfo: CoreEnvironment.deviceInfo
        )
    }

    /// Where a snapshot came from, because it decides whether the device
    /// binding is being *told* to us or *checked* against.
    enum SnapshotSource {
        /// Handed over by the phone. The phone is the authority on which
        /// device the card is registered to, so this re-baselines.
        case phone
        /// Fetched by this watch on its own. Nobody vouched for it, so this is
        /// the one that compares.
        case api
        /// Read back from disk at launch - last known, so it compares too.
        case cache
    }

    private func apply(_ snapshot: CardSnapshot, source: SnapshotSource) {
        self.snapshot = snapshot
        reconcileDeviceBinding(snapshot, source: source)
        recompute()
        publishCardFace()
        startTicking() // the interval depends on which credential arrived
    }

    /// Hands the complication its glanceable summary - the card art, the masked
    /// number, the plan and whether it is active - or clears it when there is no
    /// account. Reloads the timeline so the face updates without waiting for the
    /// system's own budget.
    private func publishCardFace() {
        guard !isSignedOut, let snapshot else {
            SharedCardFace.clear()
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        SharedCardFace.write(
            SharedCardFace.Summary(
                hasCard: true,
                number: snapshot.card.displayNumber ?? "",
                plan: snapshot.card.planName ?? "",
                active: snapshot.card.status.name == "ACTIVE"
            ),
            art: cardArt
        )
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The device a MultiSport credential is bound to, if it has one.
    private func deviceId(of snapshot: CardSnapshot) -> String? {
        (snapshot.credential as? CheckInCredentialMultisport)?.installationId
    }

    /// Compares only while transferred. In mirror mode the phone is the
    /// authority - if it re-registers the card, the id it sends *is* the right
    /// one and adopting it is correct. Independent, there is nobody to defer
    /// to, so a changed id means the card has moved on without this watch.
    private func reconcileDeviceBinding(_ snapshot: CardSnapshot, source: SnapshotSource) {
        guard let current = deviceId(of: snapshot) else { return }

        // Anything the phone sends is the truth, not a claim to be checked -
        // it holds the registration. Comparing against it meant the transfer's
        // own snapshot was measured against a baseline recorded before it, so
        // handing the card over announced "card is on another device" the
        // moment it arrived.
        guard source != .phone else {
            receiver.setCardDeviceId(current)
            isCardElsewhere = false
            return
        }

        guard isTransferred, let held = receiver.storedCardDeviceId() else {
            receiver.setCardDeviceId(current)
            isCardElsewhere = false
            return
        }
        // Case-insensitive: a GUID's spelling is not part of its identity,
        // and the two sides of this comparison are written by different
        // platforms.
        let elsewhere = held.caseInsensitiveCompare(current) != .orderedSame
        // This watch's own check against the server is a verification in its
        // own right: a match renews the lease, a mismatch is the drift the
        // lease exists to catch.
        if source == .api {
            if !elsewhere { receiver.renewLease(verifiedAt: Date()) }
            receiver.setDrift(elsewhere)
        }
        isCardElsewhere = elsewhere || receiver.storedDrift()
    }

    /// The lease, re-read from disk: the receiver renews it when the phone's
    /// attestation lands, and it expires on its own, so nothing here caches
    /// a verdict.
    private func refreshLease() {
        guard isTransferred else {
            isLeaseValid = true
            leaseExpiresAt = nil
            return
        }
        let verifiedAt = receiver.storedLastVerifiedAt()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        isLeaseValid = WatchLease.shared.isValid(lastVerifiedMillis: verifiedAt.map { KotlinLong(value: $0) }, nowMillis: now)
            && !receiver.storedDrift()
        leaseExpiresAt = verifiedAt.map {
            Date(timeIntervalSince1970: Double(WatchLease.shared.expiresAtMillis(lastVerifiedMillis: $0)) / 1000)
        }
    }

    private func recompute() {
        guard let snapshot else { return }
        code = CheckInCodeEngine.shared.render(
            credential: snapshot.credential,
            nowMillis: Int64(Date().timeIntervalSince1970 * 1000),
            serverTime: false
        )
        nextCodeRefreshAt = Date().addingTimeInterval(codeRefreshInterval)
        refreshLease()
        // Re-checked on every refresh, not only when the delegate fires. The
        // custody rule is what decides whether this code may be on screen at
        // all, so it is worth confirming each time the code is redrawn rather
        // than trusting a notification to have arrived.
        isPhoneReachable = receiver.isPhoneReachableNow
        isSessionReady = receiver.isSessionReadyNow
        updatePresence()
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
