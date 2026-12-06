import Shared
import SwiftUI

/// The phone app's root: the wallet, with the cards behind it.
///
/// The wallet is the home screen whenever there is anything in it - a
/// provider account, or a card of the person's own - and a welcome screen
/// stands in until then. A provider account is one more way to add a card,
/// so the region pick and the sign-in are steps of "add a card" and not a
/// gate in front of the app. Signing out empties one slot, not the wallet.
struct RootView: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    /// Once per launch: backing out to the wallet has to stay at the wallet.
    @State private var didOpenDefault = false
    @State private var unseenCount: Int = 0
    @State private var selectedTab = 0
    /// Which card is open on the Cards tab: nil for the wallet,
    /// the account type's id for the account card, else a local card's id -
    /// the ids `walletEntries` uses.
    @State private var openCard: String?
    /// The card that has just landed back in the wallet - see `cardsTab`.
    @State private var settling: String?
    /// The card whose page is on screen. It lags `openCard` on the way back,
    /// so the card can fly home before its page goes.
    @State private var shownCard: String?
    /// The card's flight, in global coordinates: from the tile it left, to
    /// where its page shows it. `flight` is how far along it is - 0 in the
    /// stack, 1 on the page - and `landed` that the page's own copy has taken
    /// over from the flying one.
    @State private var flightSource: CGRect = .zero
    @State private var flightTarget: CardAnchorFrame = .none
    @State private var flight: CGFloat = 0
    @State private var landed = true
    /// Opened, and waiting for the page to say where its card sits.
    @State private var awaitingTarget = false
    /// The card is being pulled back to the wallet by a finger on the edge.
    @State private var pullingBack = false
    @State private var cardsArea: CGRect = .zero
    /// Where each card sits in the wallet, so it can fly home. Held by
    /// reference: it is written whenever a tile moves - every frame while
    /// the stack slides - and is read only when a card closes, so writing it
    /// must not redraw the whole app each time.
    @State private var tileFrames = TileFrames()
    @State private var membershipStep: MembershipStep?
    @State private var showAddChooser = false
    @State private var editor: EditorRequest?
    @State private var showSettings = false
    @State private var showsLanguageOffer = false
    @State private var offeredLanguage: AppLanguage?
    @AppStorage("languageRevision") private var languageRevision = 0

    private static var membershipCard: String { CardTypes.account.id }

    /// Adding a membership card: the region first, then the account.
    private enum MembershipStep: Identifiable {
        case region, signIn
        var id: Self { self }
    }

    private struct EditorRequest: Identifiable {
        let id = UUID()
        let initial: LocalCard?
        let scanFirst: Bool
    }

    @AppStorage("permissionsIntroDone") private var permissionsIntroDone = false
    /// A developer's look at the first screen with the wallet left as it is:
    /// see Settings. Ends by its own button, or when a card is added from it.
    @AppStorage("welcomePreview") private var welcomePreview = false

    /// The card types with a card in the wallet: the ones whose places the map shows.
    private var mapTypes: [ProviderChoice] {
        model.walletEntries.compactMap { entry in
            if case .account(let provider) = entry.type.origin { return provider }
            return nil
        }
    }

    private var permissionsIntroShown: Binding<Bool> {
        Binding(
            get: {
                !permissionsIntroDone && model.hasCards && !welcomePreview && membershipStep == nil
                    && !showAddChooser && editor == nil && !CoreEnvironment.isReviewMode
            },
            set: { shown in if !shown { permissionsIntroDone = true } }
        )
    }

    var body: some View {
        Group {
            if model.hasCards && !welcomePreview {
                TabView(selection: tabSelection) {
                    cardsTab
                        .tabItem { Label("Cards", systemImage: "creditcard") }
                        .tag(0)
                    // Every added card's places on one map, when a card
                    // here has places to show.
                    if !mapTypes.isEmpty {
                        PlacesMap(types: mapTypes)
                            .tabItem { Label("Map", systemImage: "map") }
                            .tag(3)
                    }
                    if model.isSignedIn {
                        NotificationsScreen(unseenCount: $unseenCount)
                            .tabItem { Label("Alerts", systemImage: "bell") }
                            .badge(unseenCount)
                            .tag(1)
                    }
                    SettingsScreen(onAddMembership: { startMembership($0) })
                        .tabItem { Label("Settings", systemImage: "gearshape") }
                        .tag(2)
                }
                .task(id: model.isSignedIn) { await refreshUnseenCount() }
            } else {
                WelcomeScreen(
                    onAdd: { showAddChooser = true },
                    onOpenSettings: { showSettings = true },
                    onBack: model.hasCards ? { welcomePreview = false } : nil
                )
            }
        }
        // A card added from the previewed first screen ends the preview.
        .onChange(of: model.walletEntries.count) { _, _ in welcomePreview = false }
        // The default card opens first, chosen in Settings - the same card
        // the watch opens on. With one card there is nothing to choose
        // between, and the wallet shows as it always has.
        .onAppear {
            guard !didOpenDefault else { return }
            didOpenDefault = true
            let ids = model.walletEntries.map(\.id)
            guard ids.count > 1 else { return }
            openCard = DefaultCard.resolve(stored: DefaultCard.stored, entryIds: ids)
        }
        // The watch lists the person's own cards too, so every change to
        // them goes to the wrist.
        .onChange(of: model.localCards) { _, _ in
            connectivity.sendPreferences()
            // A card removed - from its own page of settings - closes its screen.
            if let id = openCard, id != Self.membershipCard, !model.localCards.contains(where: { $0.id == id }) {
                ScreenBrightness.shared.restore()
                openCard = nil
            }
        }
        // A new account opens on its card; a sign-out that empties the wallet
        // falls back to the welcome screen on its own, and one that does not
        // falls back to the wallet, where the remaining cards are.
        .onChange(of: model.isSignedIn) { _, signedIn in
            if signedIn {
                membershipStep = nil
                selectedTab = 0
                openCard = Self.membershipCard
            } else if openCard == Self.membershipCard {
                ScreenBrightness.shared.restore()
                openCard = nil
                if selectedTab == 1 { selectedTab = 0 }
            }
        }
        // Once, when there is a card to make smarter: what the app would
        // like to be allowed, and why. Not over a sign-in or another sheet.
        .sheet(isPresented: permissionsIntroShown) {
            PermissionsIntro { permissionsIntroDone = true }
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showAddChooser) {
            AddCardChooser(
                isInWallet: { type in model.walletEntries.contains { $0.type.id == type.id } }
            ) { choice in
                showAddChooser = false
                // A beat after the dismissal: two sheets presented from the
                // same view in one runloop turn and the second is swallowed.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    switch choice {
                    case .scan: editor = EditorRequest(initial: nil, scanFirst: true)
                    case .manual: editor = EditorRequest(initial: nil, scanFirst: false)
                    case .membership(let provider): startMembership(provider)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $editor) { request in
            LocalCardEditor(initial: request.initial, scanFirst: request.scanFirst) { saved in
                selectedTab = 0
                openCard = saved.id
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsScreen(onClose: { showSettings = false }, onAddMembership: { provider in
                showSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { startMembership(provider) }
            })
        }
        // The region, then the account. Picking a region selects the
        // provider's backend for that country.
        .fullScreenCover(item: $membershipStep) { step in
            switch step {
            case .region:
                RegionPickerScreen(onSelect: { code in
                    CoreEnvironment.region = code
                    CoreEnvironment.provider = .multisport
                    model.replaceClient(CoreEnvironment.rebuildClient())
                    offerRegionLanguage(for: code)
                    membershipStep = .signIn
                }, showsCancel: true)
            case .signIn:
                SignInScreen(onCancel: { membershipStep = nil })
            }
        }
        // Asked rather than done: somebody with a Czech card and an English
        // phone has chosen English on purpose, and a first launch that silently
        // answers in a language they did not pick is a worse greeting than a
        // question.
        .alert(offeredLanguage?.endonym ?? "", isPresented: $showsLanguageOffer) {
            Button("Switch") {
                guard let offered = offeredLanguage else { return }
                Localization.preference = offered.code
                Localization.apply()
                languageRevision += 1
            }
            Button("Keep \(Localization.effective.endonym)", role: .cancel) {}
        } message: {
            Text("Your card's region uses this language. Switch the app to it?")
        }
    }

    /// The Cards tab: the wallet, with the open card over it.
    ///
    /// Opening a card is the Wallet app's: the card leaves its place in the
    /// stack and flies to where its page shows the card, the page comes up
    /// around it and the other cards slide down off the screen. Closing flies it back
    /// into its slot as the page goes and the others come back up. See
    /// `CardFlight`.
    private var cardsTab: some View {
        ZStack {
            WalletScreen(
                onOpen: { id, frame in open(id, from: frame) },
                onAdd: { showAddChooser = true },
                openCard: shownCard,
                hiddenCard: shownCard,
                awayProgress: flight,
                onTileFrame: { id, frame in tileFrames.frames[id] = frame }
            )

            Group {
                if shownCard == Self.membershipCard, model.isSignedIn {
                    CardScreen(onBack: closeCard)
                } else if let id = shownCard, let card = model.localCards.first(where: { $0.id == id }) {
                    LocalCardScreen(card: card, onBack: closeCard)
                        .id(id)
                }
            }
            .background(Color(.systemBackground))
            // Faded as one picture rather than layer by layer.
            .compositingGroup()
            .modifier(PageFade(progress: flight))
            .allowsHitTesting(landed)
            .environment(\.cardLanded, landed)
            .environment(\.reportCardAnchor, { frame in
                flightTarget = frame
                if awaitingTarget { fly() }
            })
            .transition(.identity)
            .zIndex(1)

            // Back with a swipe in from the left edge, as everywhere on the
            // phone: the card's page is not a pushed screen, so the system's
            // own back swipe does not exist here. The card follows the
            // finger - its page fading, the wallet's other cards rising - and
            // letting go finishes the way home or puts the page back. A strip
            // along the edge, below the bar so the way back keeps its taps.
            if shownCard != nil, landed || pullingBack {
                Color.clear
                    .frame(width: 24)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .padding(.top, 120)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .gesture(
                        DragGesture(minimumDistance: 8, coordinateSpace: .global)
                            .onChanged { drag in pullBack(by: drag.translation.width) }
                            .onEnded { drag in
                                endPullBack(by: drag.translation.width, predicted: drag.predictedEndTranslation.width)
                            }
                    )
                    .zIndex(1.5)
            }

            // `settling`: the flying card stays one beat after it is home,
            // over the tile that has taken its place, so there is no frame
            // with neither.
            if let id = shownCard ?? settling, !landed || settling != nil, let tile = model.walletTile(id: id) {
                FlyingCard(
                    tile: tile,
                    from: flightSource.offsetBy(dx: -cardsArea.minX, dy: -cardsArea.minY),
                    to: flightTarget.rect.offsetBy(dx: -cardsArea.minX, dy: -cardsArea.minY),
                    toCornerRadius: flightTarget.cornerRadius,
                    // The card next down the fan, which lies over this one at
                    // home: where its top is when the flight is at 0. None
                    // for the last card.
                    nextCardTopAtHome: model.walletEntries.last?.id == id
                        ? nil : flightSource.minY - cardsArea.minY + CardStack.peek,
                    awayDistance: CardStack.awayDistance,
                    progress: flight
                )
                .zIndex(2)
            }
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { cardsArea = $0 }
        .onChange(of: openCard) { _, id in
            if let id {
                arrive(id)
            } else {
                leave()
            }
        }
    }

    /// Quick, with the slightest settle as the card lands - the Wallet app's.
    private static let flightSpring = Animation.spring(response: 0.46, dampingFraction: 0.86)

    private func open(_ id: String, from frame: CGRect) {
        settling = nil
        flightSource = frame
        openCard = id
    }

    private func closeCard() {
        openCard = nil
    }

    /// A card opened. From a tile, it waits a frame for its page to say where
    /// the card goes, then flies; opened by the app - the default card, a new
    /// account - there is no tile, and the page is simply there.
    private func arrive(_ id: String) {
        // Another account's card: it becomes the live account as it opens.
        if let type = CardTypes.type(id: id), case .account(let provider) = type.origin {
            model.activate(provider)
        }
        shownCard = id
        flightTarget = .none
        if flightSource.isEmpty {
            flight = 1
            landed = true
            awaitingTarget = false
            return
        }
        flight = 0
        landed = false
        awaitingTarget = true
        // A page with no card on it never reports one: fly anyway, to the top.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            if awaitingTarget, openCard == id { fly() }
        }
    }

    private func fly() {
        awaitingTarget = false
        let id = shownCard
        withAnimation(Self.flightSpring, completionCriteria: .logicallyComplete) {
            flight = 1
        } completion: {
            if shownCard == id, openCard == id { landed = true }
        }
    }

    /// How far across the screen a pull has to go to bring the card all the way home.
    private static let pullBackDistance: CGFloat = 300

    /// The card pulled back by the finger: the flight run by hand, from the
    /// page (1) towards the stack (0).
    private func pullBack(by distance: CGFloat) {
        guard let id = shownCard, openCard == id else { return }
        if !pullingBack {
            guard landed, !flightTarget.rect.isEmpty, !cardsArea.isEmpty else { return }
            // It flies to where its tile is now, as a tap on the way back does.
            if let home = tileFrames.frames[id], !home.isEmpty { flightSource = home }
            guard !flightSource.isEmpty else { return }
            pullingBack = true
            landed = false
        }
        // Never quite home under the finger: that is for letting go.
        flight = min(1, max(0.04, 1 - distance / Self.pullBackDistance))
    }

    private func endPullBack(by distance: CGFloat, predicted: CGFloat) {
        guard pullingBack else { return }
        pullingBack = false
        if distance > Self.pullBackDistance * 0.4 || predicted > Self.pullBackDistance * 0.9 {
            // The rest of the way, from where the finger left it.
            closeCard()
        } else {
            let id = shownCard
            withAnimation(Self.flightSpring, completionCriteria: .logicallyComplete) {
                flight = 1
            } completion: {
                if shownCard == id, openCard == id { landed = true }
            }
        }
    }

    /// Back to the wallet: the card flies home from wherever its page has it
    /// now, and the page goes only once it is there.
    private func leave() {
        // The screen dims as the card starts back, not once it is gone.
        ScreenBrightness.shared.restore()
        guard let id = shownCard else { return }
        awaitingTarget = false
        if let home = tileFrames.frames[id], !home.isEmpty { flightSource = home }
        if flightSource.isEmpty || flightTarget.rect.isEmpty || cardsArea.isEmpty {
            shownCard = nil
            flight = 0
            landed = true
            return
        }
        landed = false
        withAnimation(Self.flightSpring, completionCriteria: .logicallyComplete) {
            flight = 0
        } completion: {
            guard openCard == nil else { return }
            settling = id
            shownCard = nil
            landed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                guard settling == id else { return }
                settling = nil
                if openCard == nil { flightSource = .zero }
            }
        }
    }

    /// Adding an account card of that service: it becomes the live account -
    /// any other stays signed in beside it - and its sign-in starts, with the
    /// region first where the service has one.
    private func startMembership(_ provider: ProviderChoice) {
        model.activate(provider)
        // Only MultiSport needs a region picked first; other backends (Max
        // Fitness, Demo) have no region and sign in directly.
        membershipStep = provider.needsRegion ? .region : .signIn
    }

    /// Refuses tab changes while the card belongs to another phone.
    ///
    /// The bar stays on screen - hiding it moved the layout and told the user
    /// nothing - but it does not navigate: that state has an undismissable
    /// sheet over it, and letting the tabs work would just offer a way around
    /// a question the app means you to answer. Setting the card up here, or
    /// signing out, are the two ways forward.
    ///
    /// Done as a binding rather than `.disabled(_:)` on the TabView, which
    /// propagates through the environment into the presented sheet and would
    /// have deadened the very buttons that are the way out.
    private var tabSelection: Binding<Int> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                guard !(model.isRegisteredElsewhere && openCard == Self.membershipCard) else { return }
                selectedTab = newValue
            }
        )
    }

    /// Offers the region's own language, when the app has it and is not already
    /// speaking it. Nothing is offered to somebody who has already chosen.
    private func offerRegionLanguage(for regionCode: String) {
        guard Localization.preference == nil,
              let regional = Localization.language(forRegion: regionCode),
              regional != Localization.effective else { return }
        offeredLanguage = regional
        showsLanguageOffer = true
    }

    private func refreshUnseenCount() async {
        guard model.isSignedIn else {
            unseenCount = 0
            return
        }
        let count = (try? await model.client.fetchUnseenCount()) ?? 0
        unseenCount = Int(count)
    }
}

/// Signing in to a provider account, as the last step of adding its card.
struct SignInScreen: View {
    @EnvironmentObject private var model: CardModel
    var onCancel: (() -> Void)?
    @State private var identifier = ""
    @State private var secret = ""
    @State private var error: String?
    @State private var isWorking = false
    @State private var showSettings = false

    private var providerName: String { CoreEnvironment.provider.displayName }

    /// This region's own sign-up page, when its address is known.
    private var signUpURL: URL? {
        // MultiSport's regional portals; another service has no region.
        guard CoreEnvironment.provider == .multisport,
              let code = CoreEnvironment.region,
              let region = CoreEnvironment.regions.first(where: { $0.code == code }),
              !region.signUpUrl.isEmpty else { return nil }
        return URL(string: region.signUpUrl)
    }

    private enum Field { case identifier, secret }
    @FocusState private var focus: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        // The card being added, by its own mark: this is
                        // adding a Max Fitness card, or a MultiSport one, not
                        // signing in to the app.
                        CardTypes.account.badge(size: 76)
                        Text("Add \(providerName) card")
                            .font(.title2.weight(.semibold))
                        Text("Sign in with your \(providerName) account to add its card.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowBackground(Color.clear)
                }

                Section {
                    // No saved-password suggestions here, on purpose. The app
                    // has no associated domain - only a provider could publish
                    // one for its own site - so iOS guesses which website this
                    // sign-in belongs to, and it guesses one site for every
                    // card: MultiSport's password was offered on the Max
                    // Fitness sign-in. A wrong login one tap away is worse
                    // than none, so neither field is declared a login field;
                    // `.oneTimeCode` is what keeps iOS from deciding they are
                    // one anyway from an email field next to a secure one.
                    TextField("Email", text: $identifier)
                        .textContentType(.oneTimeCode)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .identifier)
                        .onSubmit { focus = .secret }
                    SecureField("Password", text: $secret)
                        .textContentType(.oneTimeCode)
                        .submitLabel(.go)
                        .focused($focus, equals: .secret)
                        .onSubmit { Task { await submit() } }
                } header: {
                    Text("Sign in")
                } footer: {
                    // Only where the address for this region is known: a
                    // sign-up link that opens another country's portal is worse
                    // than no link at all.
                    if let url = signUpURL {
                        HStack {
                            Spacer()
                            Link(destination: url) {
                                HStack(spacing: 3) {
                                    Text("Don't have an account yet?")
                                    Image(systemName: "arrow.up.right")
                                }
                                .font(.footnote)
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                if let error {
                    // Server bodies can run to five hundred characters of JSON.
                    // Whatever arrives here is set as a short sentence with an
                    // icon, in a row the layout can absorb - a red block that
                    // grows to fill the screen and shoves the button off it is
                    // not an error message, it is a fault report.
                    Label {
                        Text(error)
                            .font(.callout)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                    }
                    .foregroundStyle(.red)
                    .listRowBackground(Color.red.opacity(0.09))
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        // An explicit image + text, not a Label: a Label inside a
                        // width-filling prominent button drops its icon under
                        // layout pressure on some devices, which is where the
                        // arrow went missing.
                        HStack(spacing: 6) {
                            if isWorking {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.right.circle.fill")
                                Text("Sign in")
                            }
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    // Empty fields are answered here rather than by the server,
                    // which replies to them with `invalid_request` and a link to
                    // OpenIddict's documentation.
                    .disabled(isWorking || identifier.isEmpty || secret.isEmpty)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    // Said here, where the credentials are typed: whose server
                    // they go to, and whose app this is not.
                    Text("\(Brand.name) is an independent app, not affiliated with or endorsed by \(providerName). \(providerName) is a trademark of its owner. Your credentials go only to \(providerName)'s own server.")
                        .padding(.top, 8)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image("AppMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 22, height: 22)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        Text(verbatim: Brand.name)
                            .font(.headline)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsScreen(onClose: { showSettings = false })
            }
        }
    }

    private func submit() async {
        // The keyboard's Go key reaches this too, and it does not know the
        // button is disabled.
        guard !identifier.isEmpty, !secret.isEmpty else {
            error = "Enter your email and password."
            return
        }
        error = nil
        isWorking = true
        error = Self.localizedSignInError(await model.signIn(identifier: identifier, secret: secret))
        isWorking = false
    }

    /// The provider's sign-in sentences are composed in Kotlin, where the app's
    /// language switch cannot reach - and they are a fixed, known set. The
    /// known ones are re-said here in the app's language; anything novel passes
    /// through verbatim, because a verbatim oddity beats a confident sentence
    /// about something never seen.
    private static func localizedSignInError(_ message: String?) -> String? {
        switch message {
        case nil: return nil
        case "That email or password wasn't accepted.":
            return L("That email or password wasn't accepted.")
        case "Enter your email and password.":
            return L("Enter your email and password.")
        case "Too many attempts. Wait a moment and try again.":
            return L("Too many attempts. Wait a moment and try again.")
        case "The provider's server had a problem. Try again shortly.":
            return L("The provider's server had a problem. Try again shortly.")
        default: return message
        }
    }
}

/// The wallet tiles' frames, outside SwiftUI's change tracking - see `RootView.tileFrames`.
final class TileFrames {
    var frames: [String: CGRect] = [:]
}
