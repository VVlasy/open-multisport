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
    /// Likewise for the look the phone sent; the tree is rebuilt to wear it.
    @AppStorage(Appearance.revisionKey) private var themeRevision = 0

    init() { Localization.apply() }

    var body: some Scene {
        WindowGroup {
            WatchWalletScreen()
                .environmentObject(model)
                .environment(\.locale, Localization.locale)
                .environment(\.appTheme, Appearance.theme)
                .id("\(languageRevision)-\(themeRevision)")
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
/// The card lives on the iPhone. This watch is a mirror of it: it shows the
/// code the phone last sent, from its own clock, with or without the phone
/// nearby. The phone can still withdraw it - a sign-out, or a card activated
/// on another device - and then the code is blocked here too.
@MainActor
final class WatchCardModel: ObservableObject {

    @Published private(set) var snapshot: CardSnapshot?
    @Published private(set) var code: RenderedCode?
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

    /// The holder photo the phone sent, kept on disk so it is on screen at
    /// launch with no phone in range.
    @Published private(set) var avatar: UIImage?
    @Published private(set) var cardArt: UIImage?

    /// The person's own cards, mirrored from the phone like the membership
    /// card is. Fixed codes: nothing to re-derive, nothing that expires.
    @Published private(set) var localCards: [LocalCard] = []
    /// Which card opens first, as chosen on the phone. See `DefaultCard`.
    @Published private(set) var defaultCardId: String?

    /// Whether the provider's card belongs in the list: there is an account,
    /// or a card withdrawn from this watch whose notice still has something
    /// to say. Signed out, the slot is simply empty.
    var hasMembership: Bool { !isSignedOut && snapshot != nil }

    /// The account card's type, as the phone named it. Before the phone has
    /// said, the type of this watch's own provider setting.
    @Published private(set) var accountType: CardType = CardTypes.account

    /// The wallet's ids in the phone's order: the account card, then the rest.
    var entryIds: [String] {
        (hasMembership ? [accountType.id] : []) + localCards.map(\.id)
    }

    /// The card to open on launch, among the cards there are.
    var resolvedDefaultCard: String? {
        DefaultCard.resolve(stored: defaultCardId, entryIds: entryIds)
    }

    /// When the code on screen will next be re-derived. Display-only: the
    /// status line counts down to it, which is honest feedback that the code
    /// is alive without ticking the whole model once a second.
    @Published private(set) var nextCodeRefreshAt: Date?

    private let receiver = WatchConnectivityReceiver.shared
    private var ticker: Timer?

    /// What to say about the photo, or nil when there is nothing to say.
    ///
    /// Only the unhappy cases get words: at a desk the photo is either accepted
    /// or it is a conversation, and a "verified" line every time would train
    /// people to stop reading it.
    var photoWarning: String? {
        // Nothing when the banner over the code is already saying it, which it
        // is whenever the photo is the reason the code is withheld. Twice on
        // one small screen reads as two problems.
        if isPhotoUnvalidated, !isRevoked { return nil }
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
    /// The one gate for the code on this watch. Every watch is a mirror of the
    /// phone and shows the code with or without the phone nearby, so the phone
    /// being away is not a reason to hide it. If a freshness rule is ever wanted
    /// ("only while the phone confirmed the card within the last N days"), it
    /// goes here and nowhere else - the receiver already records when the phone
    /// last spoke.
    var canShowCode: Bool {
        // A revoked card is never shown, acknowledged or not. Dismissing the
        // notice means "I have read this", not "give it back" - and the code
        // is the one thing revocation exists to withdraw.
        if isRevoked { return false }
        // Belt to the sign-out's braces. The model clears the snapshot when a
        // sign-out lands, but a snapshot can arrive in the same breath as the
        // instruction that should have cleared it - and for that window this is
        // what keeps a signed-out wrist from flashing a code.
        if isSignedOut { return false }
        // Stricter than the phone, deliberately. A rejected photo is withheld
        // in both places, but a photo still *awaiting* validation is only
        // withheld here: on a phone the holder can show the reader a face, a
        // document, the official app - a wrist at a turnstile has none of that,
        // and a code the desk then queries is worse than no code at all.
        if isPhotoUnvalidated { return false }
        return true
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

    /// Drives the refresh glyph's spin.
    ///
    /// Held for at least one full turn even when the work finishes instantly -
    /// a glyph that twitches and stops reads as a failure, and the refresh is
    /// fire-and-forget anyway, so there is no completion to wait for and
    /// nothing honest to report beyond "asked".
    @Published private(set) var isRefreshing = false

    /// Once per run, and on the model so the language-switch rebuild (the
    /// tree is keyed on the language revision) cannot re-present the sheet.
    var hasAnnouncedUnavailable = false
    private var refreshStartedAt: Date?
    static let minimumSpin: TimeInterval = 0.8

    var unavailableTitle: String {
        if isSignedOut { return L("Signed out") }
        // The same words the phone uses for the same fact. "Card removed" reads
        // as something this watch did wrong; the card was activated elsewhere,
        // and the phone is just as dark as the wrist is.
        if isRevoked {
            if isRevokedForCardElsewhere { return L("Card is on another device") }
            if isRevokedForNotSetUp { return L("Card not set up yet") }
            return L("Card removed")
        }
        if isPhotoRejected { return L("Photo rejected") }
        return L("Pending photo validation")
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
            return L("This card is not active on this watch right now. Open the app on your iPhone and it comes back here.")
        }
        if isPhotoRejected {
            return L("The photo on your card was turned down. Change it on your iPhone, and the code comes back here as soon as the new one is in.")
        }
        return L("Your photo has not been checked yet. Use the card on your iPhone until it has been.")
    }

    /// Red for the states needing action; yellow for the one that resolves on
    /// its own - a photo merely waiting.
    var unavailableIsSerious: Bool { isRevoked || isPhotoRejected || isSignedOut }

    func start() {
        // Custody before the card: a snapshot cached during a signed-out or
        // revoked spell must not put a scannable code on the wrist for the
        // moment before the flags are read.
        isRevoked = receiver.isRevoked
        isRevokeAcknowledged = receiver.isRevokeAcknowledged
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
            apply(cached)
        }
        loadWallet()

        receiver.onSnapshot = { [weak self] snapshot in
            self?.apply(snapshot)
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
        receiver.onWallet = { [weak self] in
            self?.loadWallet()
        }

        receiver.activate()
        receiver.sendCheckIn()
        receiver.requestRefresh()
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
        // A sign-out or revoke can land while the app is suspended; the
        // callbacks only cover changes made while it is awake, so a wake re-reads.
        syncCustody()
        recompute()
        startTicking()
        receiver.sendCheckIn()
        WatchAppDelegate.scheduleCheckIn()
        receiver.requestRefresh()
    }

    /// Pulls every flag the phone controls from the receiver at once.
    ///
    /// This is the only place they come from after `start()`, so a change that
    /// lands while the app is open and one read back on a wake go through the
    /// same door.
    private func syncCustody() {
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
            SharedCardFace.clear()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func loadWallet() {
        let wallet = receiver.cachedWallet()
        localCards = wallet.cards
        defaultCardId = wallet.defaultCard
        if let id = wallet.accountType, let type = CardTypes.type(id: id) {
            accountType = type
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
        refreshStartedAt = Date()
        isRefreshing = true
        receiver.requestRefresh()
        endRefreshIndication()
    }

    private func endRefreshIndication() {
        let elapsed = Date().timeIntervalSince(refreshStartedAt ?? Date())
        let remaining = max(0, Self.minimumSpin - elapsed)
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
            self?.isRefreshing = false
        }
    }

    private func apply(_ snapshot: CardSnapshot) {
        self.snapshot = snapshot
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

    private func recompute() {
        guard let snapshot else { return }
        code = CheckInCodeEngine.shared.render(
            credential: snapshot.credential,
            nowMillis: Int64(Date().timeIntervalSince1970 * 1000),
            serverTime: false
        )
        nextCodeRefreshAt = Date().addingTimeInterval(codeRefreshInterval)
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
