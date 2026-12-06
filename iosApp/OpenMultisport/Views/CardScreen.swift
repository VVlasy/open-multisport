import Shared
import SwiftUI

struct CardScreen: View {
    @EnvironmentObject private var model: CardModel
    /// Back to the wallet. Nil when the screen stands on its own.
    var onBack: (() -> Void)?
    @State private var showElsewhereSheet = false
    @State private var showCardSettings = false
    /// So the sheet announces itself once per arrival at the state, not on
    /// every return to this tab.
    @State private var showCardSetup = false
    @AppStorage("cardFullBrightness") private var cardFullBrightness = true
    @State private var brightnessToken: Int?
    /// Which of the card's own views is up: the card, or the map of its places.
    @State private var section: CardSection = .card

    // Every account card type draws its own page, in its service's colours:
    // `MultisportCardBody`, `MaxFitnessCardBody`. This screen keeps what they
    // share - the bar, the sheets, the brightness, the polling. A new card
    // type adds a case to each switch below.

    /// The colour of the bar over the page.
    private var barColour: Color {
        switch CoreEnvironment.provider {
        case .multisport: return MultisportBrand.blue
        case .maxfitness: return MaxFitnessBrand.black
        }
    }

    /// The glyphs in that bar: white on MultiSport's blue, gold on Max
    /// Fitness's black.
    private var brandGlyph: Color {
        CoreEnvironment.provider == .maxfitness ? MaxFitnessBrand.gold : .white
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                // One state machine, a layout per card type: the sheets, the
                // brightness and the polling below are the same whichever
                // page the card draws.
                Group {
                    switch CoreEnvironment.provider {
                    case .multisport: MultisportCardBody(onSetUp: { showCardSetup = true })
                    case .maxfitness: MaxFitnessCardBody()
                    }
                }
                .pullRevealedUpdated(model.lastUpdated, colour: .white.opacity(0.75))
            }
            // The card's places, over the card: the bar above and the card's
            // own bar below stay where they are.
            .overlay {
                if section == .map {
                    PlacesMap(types: [CoreEnvironment.provider])
                        .transition(.opacity)
                }
            }
            // The app's bar belongs to the wallet; on a card's page the
            // bottom of the screen is the card's own - its views, side by side.
            .toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom) {
                CardSectionBar(section: $section, tint: brandGlyph)
                    .padding(.bottom, 4)
            }
            .background {
                // The service's colour, edge to edge: under the status bar
                // and the tab bar too.
                switch CoreEnvironment.provider {
                case .multisport: MultisportGround()
                case .maxfitness: MaxFitnessBrand.ground
                }
            }
            // The bar is the page's own colour: the way back and the card's
            // settings sit in it, and it is what turns the status bar light
            // over a dark page.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(barColour, for: .navigationBar)
            // MultiSport's ground has arcs that run on under the bar, so its
            // bar has no fill of its own; the bar still reads light on dark.
            .toolbarBackground(CoreEnvironment.provider == .multisport ? .hidden : .visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            // Max Fitness's sheet is white down to the bottom of the screen
            // whatever the phone's appearance, so the tab bar over it reads
            // dark on light too - in dark mode it was white on white.
            .toolbarColorScheme(CoreEnvironment.provider == .maxfitness ? .light : nil, for: .tabBar)
            .toolbar {
                if let onBack {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: onBack) {
                            HStack(spacing: 8) {
                                Image(systemName: "chevron.left")
                                    .foregroundStyle(brandGlyph)
                                // The card's mark and name, up here beside
                                // the way back, in the bar's glass.
                                CardTypes.account.badge(size: 24)
                                Text(verbatim: CardTypes.account.name)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                            }
                        }
                        .accessibilityLabel(Text("Cards"))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    DefaultCardStar(id: CardTypes.account.id, tint: brandGlyph)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showCardSettings = true } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(brandGlyph)
                    }
                    .accessibilityLabel(Text("Card settings"))
                }
                // Max Fitness has the member up here too, as its own app
                // does, beside the settings - and like the gear it opens
                // them, where the photo and its verification are.
                if CoreEnvironment.provider == .maxfitness {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showCardSettings = true } label: {
                            MaxFitnessAvatar(
                                snapshot: model.snapshot,
                                stored: AvatarStore.load(for: model.client.providerId, account: model.accountId),
                                awaitingApproval: model.memberPhotoAwaitingApproval
                            )
                            // Drawn again when the stored face changes.
                            .id(model.avatarRevision)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Card settings"))
                    }
                }
            }
            // This card's own page of Settings, the same one Settings opens.
            .sheet(isPresented: $showCardSettings) {
                SettingsScreen(onClose: { showCardSettings = false }, initialCard: CardTypes.account.id)
            }
            .sheet(isPresented: $showElsewhereSheet) {
                CardElsewhereSheet(onSetUp: {
                        // A beat after the dismissal: two sheets presented from
                        // the same view in one runloop turn and the second is
                        // swallowed.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            showCardSetup = true
                        }
                }, onSignOut: {
                    Task { await model.signOut() }
                })
            }
            .onChange(of: model.isRegisteredElsewhere) { _, elsewhere in
                if !elsewhere { model.hasAnnouncedElsewhere = false }
                announceElsewhereIfNeeded()
            }
            // The first snapshot usually lands after this screen appears, so
            // the offer cannot be made on appearance alone.
            .onChange(of: model.isCardUnregistered) { _, _ in offerSetupIfNeeded() }
            .sheet(isPresented: $showCardSetup, onDismiss: {
                // Cancelling setup must put the explanation back. The blurred
                // code has no badge and no tap target, so without this the
                // screen is left saying nothing at all - and re-announcing is
                // gated on a flag that has already been spent.
                //
                // Re-checked after the dismissal rather than during it: the
                // state may still be settling if the setup actually succeeded,
                // and two sheets in one runloop turn swallows the second.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    if model.isRegisteredElsewhere {
                        showElsewhereSheet = true
                    }
                }
            }) {
                CardSetupScreen()
            }
            .refreshable { await model.load(forceRefresh: true) }
            .alert(failedVisitTitle, isPresented: failedVisitShown) {
                Button("OK", role: .cancel) { model.dismissFailedVisit() }
            } message: {
                Text(model.failedVisit?.content ?? "")
            }
            .onAppear {
                raiseBrightness()
                announceElsewhereIfNeeded()
                offerSetupIfNeeded()
                model.cardScreenAppeared()
            }
            .onDisappear {
                restoreBrightness()
                model.cardScreenDisappeared()
                // The moment after a reader has seen the code is when the photo
                // status can legitimately flip, so this is where the official
                // app re-reads it. Nothing happens unless it was unresolved.
                Task { await model.refreshPhotoStatusIfUnresolved() }
            }
        }
    }

    /// The reader's reason, as a dialog over the code rather than instead of
    /// it: the official app swaps its QR for a red box, but a code that is
    /// gone cannot be tried again at the desk while the message is read.
    private var failedVisitShown: Binding<Bool> {
        Binding(
            get: { model.failedVisit != nil },
            set: { shown in if !shown { model.dismissFailedVisit() } }
        )
    }

    /// The server's own title where it gave one; the words are the operator's.
    private var failedVisitTitle: String {
        let title = model.failedVisit?.title ?? ""
        return title.isEmpty ? L("Check-in refused") : title
    }

    /// Opens setup when the card is on no device at all.
    ///
    /// A signed-in account with nothing registered has exactly one useful next
    /// action, and making someone find the button for it - on a screen whose
    /// main feature is a panel apologising for having no code - is asking them
    /// to work out what the app already knows. Once per run, like the notice
    /// above; Cancel setup merely dismisses in this state, so an offer that is
    /// not wanted costs a tap.
    private func offerSetupIfNeeded() {
        guard model.isCardUnregistered,
              !model.isRegisteredElsewhere,
              !model.hasOfferedSetup,
              !showCardSetup else { return }
        model.hasOfferedSetup = true
        showCardSetup = true
    }

    /// Shown on arrival at the state, and on returning to a screen that is
    /// still in it - but only once, so switching tabs is not a nag.
    private func announceElsewhereIfNeeded() {
        guard model.isRegisteredElsewhere, !model.hasAnnouncedElsewhere else { return }
        model.hasAnnouncedElsewhere = true
        showElsewhereSheet = true
    }

    /// A dim screen is the most common reason a reader will not scan - but it
    /// is the user's screen, so it is their call. Default on.
    private func raiseBrightness() {
        guard cardFullBrightness else { return }
        brightnessToken = ScreenBrightness.shared.raise()
    }

    /// Consumes the captured value, so only a raise that actually took one can
    /// restore it. Without that, turning the setting off left the last captured
    /// brightness to be re-applied on every exit.
    ///
    /// Only this screen's own raise: the card is usually back in its tile and
    /// the brightness on its way down long before this runs, and a card opened
    /// again in the meantime has raised it anew.
    private func restoreBrightness() {
        if let brightnessToken { ScreenBrightness.shared.restore(raisedBy: brightnessToken) }
        brightnessToken = nil
    }
}

struct CountdownLabel: View {
    let code: RenderedCode
    /// True for a code the device re-derives every second. Counting down from
    /// one over and over says nothing, so the label says what is happening.
    var refreshesEverySecond = false
    /// When the next redraw lands; drives the countdown for live codes.
    var nextRefreshAt: Date?

    var body: some View {
        Group {
            if code.isStale {
                label("exclamationmark.triangle", L("Expired - refresh to get a new code"))
                    .foregroundStyle(.orange)
            } else if refreshesEverySecond {
                // Nothing under a live code. It redraws by itself every few
                // seconds, and a ticking number under it was one more thing
                // to read at a turnstile - the watch dropped it too.
                EmptyView()
            } else if let remaining = code.secondsRemaining?.intValue {
                label("clock", L("New code in \(String(remaining))s"))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                label("checkmark.circle", L("This code does not expire"))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
    }

    private func label(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text)
        }
    }
}

struct StatusFooter: View {
    let status: CardModel.Status

    var body: some View {
        Group {
            switch status {
            case .offline(let message):
                Label(message, systemImage: "wifi.slash").foregroundStyle(.orange)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            case .loading:
                ProgressView()
            default:
                EmptyView()
            }
        }
        .font(.caption)
    }
}

/// A card's own views: the card itself, and the map of where it gets you in.
enum CardSection: Hashable {
    case card, map
}

/// The bar at the bottom of a card's page, where the app's own bar is on the
/// wallet: the card's views, in the same glass.
struct CardSectionBar: View {
    @Binding var section: CardSection
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 4) {
            item(.card, "Card", "qrcode")
            item(.map, "Map", "map.fill")
        }
        .padding(4)
        .modifier(BarGlass())
    }

    private func item(_ value: CardSection, _ title: LocalizedStringKey, _ symbol: String) -> some View {
        let selected = section == value
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { section = value }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                Text(title).font(.caption2.weight(.medium))
            }
            .foregroundStyle(selected ? tint : Color.primary)
            .frame(width: 92, height: 50)
            .background(selected ? Color.primary.opacity(0.12) : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The system's glass where it has it, its material where it does not.
private struct BarGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

/// A light star in a card's bar: filled on the card that opens first - in
/// the app and on the watch - and outlined, faintly, on the others. Tapping
/// an outlined one makes its card the default; tapping the filled one sets
/// no default at all. Settings has the same choice as a list.
struct DefaultCardStar: View {
    let id: String
    var tint: Color? = nil
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @AppStorage(DefaultCard.key) private var stored = ""

    private var isDefault: Bool {
        DefaultCard.resolve(stored: stored.isEmpty ? nil : stored, entryIds: model.walletEntries.map(\.id)) == id
    }

    @State private var confirming = false

    private var name: String {
        model.walletEntries.first { $0.id == id }?.title ?? ""
    }

    var body: some View {
        // With one card there is nothing to choose between.
        if model.walletEntries.count > 1 {
            Button {
                confirming = true
            } label: {
                Image(systemName: isDefault ? "star.fill" : "star")
                    .foregroundStyle(tint ?? Color.accentColor)
                    .opacity(isDefault ? 1 : 0.55)
            }
            .accessibilityLabel(Text(isDefault ? "Default card" : "Make default card"))
            // Asked first: the choice changes what opens on the phone and the
            // watch from then on, and a star is easy to brush.
            .alert(isDefault ? L("Remove default card?") : L("Make this your default card?"), isPresented: $confirming) {
                Button(isDefault ? L("Remove default") : L("Make default")) {
                    stored = isDefault ? DefaultCard.none : id
                    connectivity.sendPreferences()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(isDefault
                     ? L("No card will open by itself: the app starts on your cards, and the watch on its list.")
                     : L("It will open first in the app and on your watch."))
            }
        }
    }
}
