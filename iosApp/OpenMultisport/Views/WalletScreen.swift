import Shared
import SwiftUI

/// How a card can be added. The chooser offers these; the root acts on the choice.
enum AddCardChoice: Identifiable, Hashable {
    case scan, manual
    /// An account card of that service: sign in to it.
    case membership(ProviderChoice)
    var id: Self { self }
}

/// The wallet: every card on this phone, fanned the way a wallet app fans
/// them - each a full card, overlapping the one above so only its top strip
/// shows, the last one whole. Tapping a card opens it.
///
/// The membership card - the one a provider account supplies, with its live
/// code, its photo and its custody rules - is a card like any other here. The
/// rest are the person's own: a name and a fixed code, scanned or typed in.
/// The screen does not know which gym any of them opens, and that is the
/// point: the app is a wallet, and a provider is one thing that can be in it.
struct WalletScreen: View {
    @EnvironmentObject private var model: CardModel
    /// A tile tapped, by its `walletEntries` id, with its frame in global
    /// coordinates: the card flies out of it.
    var onOpen: (String, CGRect) -> Void
    var onAdd: () -> Void
    /// The card open over the wallet, by its `walletEntries` id: the rest of
    /// the stack slides down off the screen, and back up as it closes.
    var openCard: String? = nil
    /// The card on its way to or from its page, or on it: its tile is empty
    /// meanwhile, since the card itself is up there.
    var hiddenCard: String? = nil
    /// How far that card's flight is - see `CardStack`.
    var awayProgress: CGFloat = 0

    /// A card is being held and dragged to a new place.
    @State private var reordering = false
    /// The scroll view's rubber band - see `CardStack.scrollPull`.
    @State private var scrollPull: CGFloat?
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @AppStorage(DefaultCard.key) private var storedDefault = ""
    /// What the actions behind a swiped card asked for, by card id.
    @State private var showMap = false
    @State private var settingsFor: CardID?
    @State private var removing: CardID?
    @State private var defaultFor: CardID?

    struct CardID: Identifiable { let id: String }

    /// The card types with a card in the wallet: the ones whose places the map shows.
    private var mapTypes: [ProviderChoice] {
        model.walletEntries.compactMap { entry in
            if case .account(let provider) = entry.type.origin { return provider }
            return nil
        }
    }

    private var defaultCard: String? {
        DefaultCard.resolve(stored: storedDefault.isEmpty ? nil : storedDefault, entryIds: model.walletEntries.map(\.id))
    }

    private func cardName(_ id: String) -> String {
        model.walletEntries.first { $0.id == id }.map { $0.local?.name ?? $0.type.name } ?? ""
    }

    private func perform(_ action: CardSwipeAction, on id: String) {
        switch action {
        case .makeDefault: defaultFor = CardID(id: id)
        case .settings: settingsFor = CardID(id: id)
        case .remove: removing = CardID(id: id)
        }
    }

    /// Takes the card from the wallet: a card of the person's own is deleted,
    /// an account's card signed out of - the same as Remove card in its
    /// settings.
    private func remove(_ id: String) {
        guard let entry = model.walletEntries.first(where: { $0.id == id }) else { return }
        if entry.local != nil {
            model.deleteLocalCard(id: id)
        } else if case .account(let provider) = entry.type.origin {
            model.activate(provider)
            Task { await model.signOut() }
        }
    }

    /// The wallet's own bar shows only with no card's page over it.
    private var barShown: Bool { openCard == nil && hiddenCard == nil }
    /// Each tile's frame in global coordinates, as it moves: a card closing
    /// flies back to its slot even when it was opened by the app, not a tap.
    var onTileFrame: (String, CGRect) -> Void = { _, _ in }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    let tiles = self.tiles
                    if tiles.isEmpty {
                        ContentUnavailableView {
                            Label("No cards yet", systemImage: "creditcard")
                        } description: {
                            Text("Add a QR code or barcode from any gym, or sign in to a membership provider to add its card.")
                        } actions: {
                            Button("Add a card", action: onAdd)
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 40)
                    } else {
                        // Every added card's places on one map. It goes
                        // with the bar while a card's page is up.
                        if !mapTypes.isEmpty {
                            WalletMapCard { showMap = true }
                                .opacity(barShown ? 1 : 0)
                                .animation(.easeOut(duration: 0.18), value: barShown)
                        }
                        CardStack(tiles: tiles, openCard: openCard, hiddenCard: hiddenCard, awayProgress: awayProgress, reordering: $reordering, scrollPull: scrollPull, onOpen: onOpen, onTileFrame: onTileFrame, onMove: { model.moveWalletCard($0, to: $1) }, defaultCard: defaultCard, onAction: perform)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .coordinateSpace(name: CardStack.scrollSpace)
            // A held card is moved by the finger, not the page under it.
            .scrollDisabled(reordering)
            // Bounces however few cards there are, so the fan can open on a pull.
            .scrollBounceBehavior(.always)
            .modifier(ScrollPullReader(pull: $scrollPull))
            .modifier(NoTopEdgeDim())
            .fullScreenCover(isPresented: $showMap) {
                NavigationStack {
                    PlacesMap(types: mapTypes)
                        .navigationTitle("Places")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showMap = false }
                            }
                        }
                }
            }
            // The actions behind a swiped card.
            .sheet(item: $settingsFor) { card in
                SettingsScreen(onClose: { settingsFor = nil }, initialCard: card.id)
            }
            .alert(
                defaultCard == defaultFor?.id ? L("Remove default card?") : L("Make this your default card?"),
                isPresented: Binding(get: { defaultFor != nil }, set: { if !$0 { defaultFor = nil } }),
                presenting: defaultFor
            ) { card in
                let isDefault = defaultCard == card.id
                Button(isDefault ? L("Remove default") : L("Make default")) {
                    storedDefault = isDefault ? DefaultCard.none : card.id
                    connectivity.sendPreferences()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                Button("Cancel", role: .cancel) {}
            } message: { card in
                Text(defaultCard == card.id
                     ? L("No card will open by itself: the app starts on your cards, and the watch on its list.")
                     : L("It will open first in the app and on your watch."))
            }
            .confirmationDialog(
                "Remove card",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible,
                presenting: removing
            ) { card in
                Button("Remove card", role: .destructive) { remove(card.id) }
                Button("Cancel", role: .cancel) {}
            } message: { card in
                Text(L("Remove \(cardName(card.id)) from this phone and your watch? You can add it again later."))
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { walletBar }
        }
    }

    /// The wallet's bar: the app's mark and name on the left, in the bar's
    /// glass as a card's page has its own, and adding a card on the right.
    ///
    /// It goes blank while a card's page is over it: two bars drawn through
    /// each other was what flickered at the top as a card opened and closed.
    /// Its items stay in place, unseen, so the bar keeps its height and the
    /// cards under it do not jump - and on iOS 26 their glass goes with them,
    /// or the bar showed two empty pills while a card flew home. Both come
    /// back together, the items rising into place as they fade in.
    @ToolbarContentBuilder
    private var walletBar: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { titleItem }
                .sharedBackgroundVisibility(barShown ? .visible : .hidden)
            ToolbarItem(placement: .topBarTrailing) { addItem }
                .sharedBackgroundVisibility(barShown ? .visible : .hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { titleItem }
            ToolbarItem(placement: .topBarTrailing) { addItem }
        }
    }

    private var titleItem: some View {
        HStack(spacing: 8) {
            Image("AppMark")
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            Text(verbatim: Brand.name)
                .font(.headline)
        }
        // Its own width: left to the bar, the glass was a circle with the
        // name cut off after its first letter.
        .fixedSize()
        .padding(.horizontal, 6)
        .modifier(BarItemReveal(shown: barShown))
    }

    private var addItem: some View {
        Button(action: onAdd) {
            Image(systemName: "plus")
        }
        .accessibilityLabel(Text("Add a card"))
        .modifier(BarItemReveal(shown: barShown))
        .disabled(!barShown)
    }

    /// The wallet's cards, from the card registry - see `CardTypes`. The
    /// screen knows how to draw a tile, not which services exist.
    private var tiles: [WalletTile] { model.walletEntries.map(WalletTile.init) }
}

/// One card's face, as the wallet stacks it and as its own page shows it at
/// the top: the same picture in both places, so opening a card is the card
/// itself moving from one to the other.
struct WalletTile: Identifiable {
    let id: String
    let colour: Color
    let symbol: String
    let art: URL?
    /// The bundled picture, for a service that sends none.
    var artAsset: String? = nil
    let title: String
    let subtitle: String
    let trailing: String?

    init(_ entry: WalletEntry) {
        id = entry.id
        if let card = entry.local {
            colour = card.tileColour
            symbol = CodeRenderer.isLinear(card.symbology.name) ? "barcode" : "qrcode"
            art = nil
            title = card.name
            subtitle = card.note.isEmpty ? symbologyLabel(card.symbology) : card.note
            trailing = nil
        } else {
            colour = Color("AccentColor")
            symbol = entry.type.symbol
            // The service's own card art, downloaded with the card: the
            // tile wears the card it opens.
            art = entry.art
            artAsset = entry.artAsset
            title = entry.title
            // The art already names the service, so its face names the plan
            // alone, or nothing: "Max Fitness" under Max Fitness's logo said
            // it twice.
            subtitle = (entry.art != nil || entry.artAsset != nil) ? entry.plan : entry.subtitle
            trailing = entry.status
        }
    }
}

extension CardModel {
    /// The face of the wallet card with this id, if it is in the wallet.
    func walletTile(id: String) -> WalletTile? {
        walletEntries.first { $0.id == id }.map(WalletTile.init)
    }
}

/// The fan. Each card sits `peek` lower than the one before and draws over
/// it, so a stack of N shows N-1 strips and one whole card. The stack is a
/// table of contents, not a place to read a code from.
///
/// It moves the way the Wallet app's does:
/// - Pulled down past the top, the fan opens up - each strip grows - and
///   pushed up past the end it closes up; both ride on the scroll view's own
///   rubber band, so letting go springs back with the system's physics.
/// - Held, a card lifts and follows the finger; the others make room where
///   it would go, and it drops into that place, which is kept.
///
/// Opening a card clears the way the Wallet app does: the tapped card stays
/// where it is to grow out of, and every other card slides down off the
/// bottom of the screen; closing brings them back up as the card shrinks into
/// its place. The slide is not an animation of its own: it is the card's
/// flight, `awayProgress`, so the two move as one on every frame - two
/// springs side by side drifted apart, and the card flew in over cards that
/// were not back yet.
struct CardStack: View {
    let tiles: [WalletTile]
    var openCard: String?
    var hiddenCard: String?
    /// How far the open card's flight is: 0 home in the stack, 1 on its page.
    var awayProgress: CGFloat = 0
    /// True while a card is held: the scroll view must not scroll under it.
    @Binding var reordering: Bool
    /// How far the scroll view is pulled past its top (positive) or pushed
    /// past its end (negative), as the scroll view itself reports it. Nil
    /// where it cannot (before iOS 18): the stack measures its own place
    /// then.
    var scrollPull: CGFloat? = nil
    let onOpen: (String, CGRect) -> Void
    let onTileFrame: (String, CGRect) -> Void
    let onMove: (String, Int) -> Void
    /// The card that opens first, for the star behind each card.
    var defaultCard: String? = nil
    /// One of the actions behind a card swiped to the left.
    var onAction: (CardSwipeAction, String) -> Void = { _, _ in }
    /// How far down each card sits from the one before: the strip of it that shows.
    static let peek: CGFloat = 76
    /// How far the other cards go down: far enough that a card that started
    /// at the top is gone too.
    static var awayDistance: CGFloat { UIScreen.main.bounds.height }
    /// The scroll view the stack is in, for measuring its rubber band.
    static let scrollSpace = "walletScroll"
    /// The stack's width, measured: a card is as tall as its width makes it.
    @State private var width: CGFloat = 358
    /// Where the stack's top sits in the scroll view at rest, and where it
    /// is now: the difference is how far it has been pulled or pushed.
    @State private var restTop: CGFloat?
    @State private var top: CGFloat = 0
    /// The card held, and how far it has been dragged from its place.
    @State private var held: String?
    @State private var heldDrag: CGFloat = 0
    @State private var heldTarget: Int?
    /// The card swiped open to its actions, and how far it is pushed left.
    @State private var swiped: String?
    @State private var swipeOffset: CGFloat = 0
    /// The width of the actions behind a swiped card.
    static let actionsWidth: CGFloat = 204

    /// ID-1, the size of a bank card - 85.60 by 53.98 mm. The provider's card
    /// art is drawn to it, so anything else either crops it or stretches it.
    static let cardAspect: CGFloat = 85.60 / 53.98

    private var cardHeight: CGFloat { (width / Self.cardAspect).rounded() }

    /// How much more (or less) room each strip gets for the rubber band:
    /// pulled down, half the pull per strip, as the Wallet app's fan opens;
    /// pushed up, a quarter, and never less than half a strip.
    private var stripStretch: CGFloat {
        guard held == nil else { return 0 }
        let pull: CGFloat
        if let scrollPull {
            pull = scrollPull
        } else {
            guard let restTop else { return 0 }
            // A few points either way are not a pull: measured from the
            // stack's own place, the bars above and below coming and going
            // read as one, and the fan moved a hair after a card landed.
            let raw = top - restTop
            pull = raw > 0 ? max(raw - 8, 0) : min(raw + 8, 0)
        }
        return pull > 0 ? pull * 0.5 : max(pull * 0.25, -Self.peek * 0.5)
    }

    /// The cards in the order they are drawn: the held one where it would go.
    private var placed: [WalletTile] {
        guard let held, let target = heldTarget, let tile = tiles.first(where: { $0.id == held }) else { return tiles }
        var order = tiles.filter { $0.id != held }
        order.insert(tile, at: min(target, order.count))
        return order
    }

    var body: some View {
        let strip = Self.peek + stripStretch
        let placed = self.placed
        ZStack(alignment: .top) {
            let openIndex = tiles.firstIndex { $0.id == openCard }
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                let away = openIndex != nil && index != openIndex
                let slot = CGFloat(placed.firstIndex { $0.id == tile.id } ?? index)
                let isHeld = tile.id == held
                let isSwiped = tile.id == swiped
                // Behind the swiped card, in the strip of it that shows - the
                // whole card for the last one - over the card behind it.
                if isSwiped {
                    CardSwipeActions(
                        height: index == tiles.count - 1 ? cardHeight : strip,
                        isDefault: defaultCard == tile.id,
                        reveal: min(1, -swipeOffset / Self.actionsWidth),
                        onAction: { action in
                            closeSwipe()
                            onAction(action, tile.id)
                        }
                    )
                    .frame(height: cardHeight, alignment: .top)
                    .offset(y: strip * slot)
                    .zIndex(Double(slot) - 0.5)
                }
                WalletCard(
                    tile: tile,
                    height: cardHeight,
                    lifted: isHeld,
                    onTap: { frame in
                        // A tap on a swiped card puts it back first.
                        if swiped != nil { closeSwipe() } else { onOpen(tile.id, frame) }
                    },
                    onFrame: { onTileFrame(tile.id, $0) },
                    onHold: { closeSwipe(); lift(tile.id) },
                    onDrag: { drag(tile.id, by: $0) },
                    onDrop: { drop(tile.id) },
                    onSwipe: { swipe(tile.id, by: $0) },
                    onSwipeEnd: { endSwipe(tile.id, by: $0, velocity: $1) }
                )
                .opacity(tile.id == hiddenCard ? 0 : 1)
                .offset(x: isSwiped ? swipeOffset : 0, y: isHeld ? Self.peek * CGFloat(index) + heldDrag : strip * slot)
                // Off the screen and back on the flight's progress, held
                // between its ends on every frame of the spring - see
                // `AwayOffset`.
                .modifier(AwayOffset(distance: away ? Self.awayDistance : 0, progress: awayProgress))
                // Over every other card while held.
                .zIndex(isHeld ? 1000 : Double(slot))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight + Self.peek * CGFloat(max(tiles.count - 1, 0)), alignment: .top)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named(Self.scrollSpace)).minY }) { value in
            top = value
            // The first place it is laid out, before anyone touches it.
            if restTop == nil { restTop = value }
        }
    }

    /// Where a swipe started from: open cards start from their open place.
    @State private var swipeStart: CGFloat = 0

    private func swipe(_ id: String, by translation: CGFloat) {
        guard openCard == nil, held == nil else { return }
        if swiped != id {
            // Another card's actions close as this one opens.
            swiped = id
            swipeStart = 0
        } else if translation == 0 {
            swipeStart = swipeOffset
        }
        let raw = swipeStart + translation
        // Past its actions it moves on with resistance; it does not go right.
        let limit = -Self.actionsWidth
        swipeOffset = raw < limit ? limit + (raw - limit) * 0.3 : min(raw, 0)
    }

    private func endSwipe(_ id: String, by translation: CGFloat, velocity: CGFloat) {
        guard swiped == id else { return }
        let open = swipeOffset < -Self.actionsWidth / 2 || velocity < -600
        if open && velocity < 600 {
            withAnimation(Self.reflow) { swipeOffset = -Self.actionsWidth }
        } else {
            closeSwipe()
        }
    }

    private func closeSwipe() {
        guard swiped != nil else { return }
        withAnimation(Self.reflow) { swipeOffset = 0 } completion: {
            if swipeOffset == 0 { swiped = nil }
        }
    }

    private func lift(_ id: String) {
        guard openCard == nil, tiles.count > 1 else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(Self.reflow) {
            held = id
            heldDrag = 0
            heldTarget = tiles.firstIndex { $0.id == id }
        }
        reordering = true
    }

    private func drag(_ id: String, by translation: CGFloat) {
        guard held == id, let home = tiles.firstIndex(where: { $0.id == id }) else { return }
        heldDrag = translation
        let target = min(max(Int(((CGFloat(home) * Self.peek + translation) / Self.peek).rounded()), 0), tiles.count - 1)
        if target != heldTarget {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(Self.reflow) { heldTarget = target }
        }
    }

    private func drop(_ id: String) {
        guard held == id else { return }
        let target = heldTarget
        withAnimation(Self.reflow) {
            if let target { onMove(id, target) }
            held = nil
            heldDrag = 0
            heldTarget = nil
        }
        reordering = false
    }

    /// The others making room, and the held card settling into its place.
    private static let reflow = Animation.spring(response: 0.34, dampingFraction: 0.82)
}

/// How far a scroll view is pulled past its top or pushed past its end, as
/// it reports it itself - its content offset against its insets, which the
/// bars coming and going do not disturb. iOS 18 and later.
private struct ScrollPullReader: ViewModifier {
    @Binding var pull: CGFloat?

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                let top = -(geometry.contentOffset.y + geometry.contentInsets.top)
                if top > 0 { return top }
                // Past the end: how far beyond the furthest it can scroll.
                let maxOffset = max(geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.containerSize.height, 0)
                let beyond = geometry.contentOffset.y + geometry.contentInsets.top - maxOffset
                return beyond > 0 ? -beyond : 0
            } action: { _, value in
                pull = value
            }
        } else {
            content
        }
    }
}

/// A card's slide off the screen and back as another flies, on that flight's
/// progress. Animatable, so the progress is held between 0 and 1 on every
/// frame of the spring: an offset animated on its own ran past its end with
/// the spring, and the card under a closing one rose a few points above its
/// place as that card landed, then dropped back.
private struct AwayOffset: ViewModifier, Animatable {
    let distance: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.offset(y: distance * min(max(progress, 0), 1))
    }
}

/// No fade under the wallet's bar. iOS 26 dims and softens whatever scrolls
/// beneath the top bar; the fan's top card sits right under it, and dimmed
/// there it read as a shadow on the card's top edge - most of all as a card
/// flew past it. The wallet's bar has nothing to keep legible over the cards.
private struct NoTopEdgeDim: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

/// The wallet's way to the map of every added card's places: a slim card
/// of its own, above the stack.
private struct WalletMapCard: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "map.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color("AccentColor"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Map").font(.headline)
                    Text("Places your cards get you into")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: WalletCardFace.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// What a card swiped to the left offers behind it.
enum CardSwipeAction {
    case makeDefault, settings, remove
}

/// The buttons behind a card swiped to the left: make it the card that opens
/// first (or stop it being that), its settings, and removing it. They come
/// in with the swipe, the nearest first.
private struct CardSwipeActions: View {
    let height: CGFloat
    let isDefault: Bool
    /// How far the card has been pushed aside, 0 to 1.
    var reveal: CGFloat
    let onAction: (CardSwipeAction) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            button(isDefault ? "star.slash.fill" : "star.fill", tint: Color(red: 0.95, green: 0.72, blue: 0.15),
                   label: isDefault ? "Remove default" : "Make default", order: 2) { onAction(.makeDefault) }
            button("gearshape.fill", tint: Color(white: 0.45), label: "Card settings", order: 1) { onAction(.settings) }
            button("trash.fill", tint: .red, label: "Remove card", order: 0) { onAction(.remove) }
        }
        .padding(.trailing, 14)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: WalletCardFace.cornerRadius, style: .continuous))
    }

    private func button(_ symbol: String, tint: Color, label: LocalizedStringKey, order: Int, action: @escaping () -> Void) -> some View {
        // The one by the card's edge first, the others a beat behind.
        let shown = min(max(reveal * 1.6 - CGFloat(order) * 0.25, 0), 1)
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(tint, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .scaleEffect(0.6 + 0.4 * shown)
        .opacity(Double(shown))
    }
}

/// A bar item coming back as a card lands home: it fades in and rises a few
/// points into place, rather than appearing at once. On the item alone: on
/// the whole wallet it also faded the card in as it landed, a blink at the
/// end of the way.
private struct BarItemReveal: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.9)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: shown)
    }
}

/// A tile in the stack: the card's face, tappable, with a shadow under it.
/// Held, it lifts and follows the finger.
private struct WalletCard: View {
    let tile: WalletTile
    let height: CGFloat
    var lifted = false
    let onTap: (CGRect) -> Void
    let onFrame: (CGRect) -> Void
    let onHold: () -> Void
    let onDrag: (CGFloat) -> Void
    let onDrop: () -> Void
    let onSwipe: (CGFloat) -> Void
    let onSwipeEnd: (CGFloat, CGFloat) -> Void
    /// By reference, like `RootView.tileFrames`: written on every frame of
    /// a slide, read only on a tap.
    @State private var frame = TileFrameBox()

    var body: some View {
        WalletCardFace(tile: tile)
            .frame(height: height)
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
            .scaleEffect(lifted ? 1.03 : 1)
            // Taps and holds go through UIKit: a SwiftUI drag gesture on a
            // card kept the scroll view from scrolling when the finger
            // started on one, and the fan could not be pulled open there.
            // A UIKit long press fails as soon as the finger moves early,
            // so the scroll view's pan carries on as it does anywhere else.
            .overlay {
                TileTouches(
                    onTap: { onTap(frame.rect) },
                    onHold: onHold,
                    onDrag: onDrag,
                    onDrop: onDrop,
                    onSwipe: onSwipe,
                    onSwipeEnd: onSwipeEnd
                )
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTap(frame.rect) }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                frame.rect = $0
                onFrame($0)
            }
    }
}

/// A card's taps and holds - see `WalletCard`.
private struct TileTouches: UIViewRepresentable {
    let onTap: () -> Void
    let onHold: () -> Void
    let onDrag: (CGFloat) -> Void
    let onDrop: () -> Void
    let onSwipe: (CGFloat) -> Void
    let onSwipeEnd: (CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.35
        // Sideways only: a pan that starts more across than down, so the
        // scroll view keeps every vertical drag.
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(hold)
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TileTouches
        private var start: CGPoint = .zero

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }

        @objc func panned(_ recognizer: UIPanGestureRecognizer) {
            let dx = recognizer.translation(in: nil).x
            switch recognizer.state {
            case .began:
                parent.onSwipe(0)
            case .changed:
                parent.onSwipe(dx)
            case .ended, .cancelled, .failed:
                parent.onSwipeEnd(dx, recognizer.velocity(in: nil).x)
            default:
                break
            }
        }

        init(parent: TileTouches) { self.parent = parent }

        @objc func tapped() { parent.onTap() }

        @objc func held(_ recognizer: UILongPressGestureRecognizer) {
            let point = recognizer.location(in: nil)
            switch recognizer.state {
            case .began:
                start = point
                parent.onHold()
            case .changed:
                parent.onDrag(point.y - start.y)
            case .ended, .cancelled, .failed:
                parent.onDrop()
            default:
                break
            }
        }
    }
}

private final class TileFrameBox {
    var rect: CGRect = .zero
}

/// A card drawn the size of a card - it fills whatever frame it is given,
/// which is ID-1 wherever it appears. The name and glyph sit in the top
/// strip, the only part that stays visible under the next card down; what is
/// below the strip is seen only on the last card, so it carries nothing that
/// matters.
struct WalletCardFace: View {
    let tile: WalletTile
    /// The words on the face, 0 to 1: a page that shows the bare art fades
    /// them out as the card arrives on it.
    var textOpacity: Double = 1
    /// The tile's own corners in the wallet; the flying card passes the
    /// page's as it lands, so the face is not rounder than its place there.
    var cornerRadius: CGFloat = Self.cornerRadius

    static let cornerRadius: CGFloat = 14

    var body: some View {
        // The words lie over the card rather than making it: laid out in
        // line, their padding was a size the card could not go below, and a
        // card flying to a small place on its page stopped shrinking half as
        // big again as that place and then jumped to it.
        Color.clear
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .leading) {
            if textOpacity > 0 {
                Group {
                    if tile.art != nil || tile.artAsset != nil {
                        artFace
                    } else {
                        plainFace
                    }
                }
                .opacity(textOpacity)
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .foregroundStyle(.white)
            }
        }
        .background {
            let gradient = LinearGradient(
                colors: [tile.colour, tile.colour.mixedWithBlack(0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
            if tile.art != nil || tile.artAsset != nil {
                // The provider's card picture across the whole card, the
                // way the card itself looks - the tile has the card's own
                // proportions, so nothing is cropped or stretched. A shade
                // along the bottom keeps the name and plan readable.
                Group {
                    if let artAsset = tile.artAsset {
                        Image(artAsset).resizable().scaledToFill()
                    } else {
                        CachedRemoteImage(url: tile.art, contentMode: .fill) { gradient }
                    }
                }
                    .overlay(
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0), location: 0.45),
                                .init(color: .black.opacity(0.6), location: 1),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .opacity(textOpacity)
                    )
            } else {
                gradient
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        // A hairline round the edge, so a black card keeps its shape on a
        // dark wallet. It goes with the words as the card flies to its page.
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.14 * textOpacity), lineWidth: 1)
        }
    }

    /// The provider's card: the art says which card it is, so the words sit
    /// where a printed card has them - the holder bottom left with the plan
    /// under it, the status on the right - lifted a little off the edge.
    private var artFace: some View {
        VStack(spacing: 0) {
            Spacer()
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tile.title)
                        .font(.headline)
                        .lineLimit(1)
                    if !tile.subtitle.isEmpty {
                        Text(tile.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let trailing = tile.trailing {
                    Text(trailing)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.22))
                        .clipShape(Capsule())
                }
            }
        }
        .padding(.bottom, 10)
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
    }

    private var plainFace: some View {
            VStack(alignment: .leading) {
                HStack(spacing: 12) {
                    glyph
                    Text(tile.title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let trailing = tile.trailing {
                        Text(trailing)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.18))
                            .clipShape(Capsule())
                    }
                }
                Spacer()
                HStack(alignment: .bottom) {
                    Text(tile.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "qrcode")
                        .font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
    }

    private var glyph: some View {
        Image(systemName: tile.symbol)
            .font(.system(size: 20, weight: .semibold))
            .frame(width: 40, height: 40)
            .background(Color.white.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// The first screen of a fresh install: nothing in the wallet yet. One
/// button, and Settings reachable for the language.
struct WelcomeScreen: View {
    var onAdd: () -> Void
    var onOpenSettings: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Spacer().frame(height: 40)
                    Image("LogoMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 76, height: 76)
                    Text(verbatim: Brand.name)
                        .font(.title.bold())
                    Text("Your gym cards in one place, and your check-in code on your wrist.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer().frame(height: 20)
                    Button(action: onAdd) {
                        Label("Add a card", systemImage: "plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    Text("Add a QR code or barcode from any gym, or sign in to a membership provider to add its card.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel(Text("Settings"))
                }
            }
        }
    }
}

/// Add a card: the kinds of card the registry knows, by name - see
/// `CardTypes` - each with its own way in. An account type signs in to its
/// service; the static type ("Other card") leads on to reading the code off a
/// photo or typing it in. Account types say in the same breath that this app
/// is not that service's.
struct AddCardChooser: View {
    var types: [CardType] = CardTypes.addable
    /// Whether that type's card is already in the wallet. One account per
    /// service, so an account type that is there is shown but not offered.
    var isInWallet: (CardType) -> Bool
    var onChoose: (AddCardChoice) -> Void
    @Environment(\.dismiss) private var dismiss

    private var accountNames: [String] { types.filter(\.isAccount).map(\.name) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(types) { type in
                        if case .account(let provider) = type.origin {
                            let added = isInWallet(type)
                            Button { onChoose(.membership(provider)) } label: {
                                typeRow(type, detail: added ? L("Already in your wallet.") : type.addDetail)
                            }
                            .disabled(added)
                        } else {
                            NavigationLink {
                                otherCard
                            } label: {
                                typeRow(type, detail: type.addDetail)
                            }
                        }
                    }
                } footer: {
                    ForEach(accountNames, id: \.self) { name in
                        Text("\(Brand.name) is not affiliated with \(name). \(name) is a trademark of its owner.")
                    }
                }
            }
            .navigationTitle("Add a card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    /// A card with a fixed code: read off a photo, or typed in.
    private var otherCard: some View {
        List {
            Section {
                choice(.scan, symbol: "camera.viewfinder", title: L("Read it from a photo"),
                       detail: L("Photograph the QR code or barcode on the card, or pick a screenshot of it."))
                choice(.manual, symbol: "keyboard", title: L("Enter the code by hand"),
                       detail: L("Type the number or text printed under the barcode."))
            }
        }
        .navigationTitle("Other card")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The type's icon - its own once it has one, a placeholder until then.
    private func typeRow(_ type: CardType, detail: String) -> some View {
        HStack(spacing: 12) {
            type.badge(size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(type.name).foregroundStyle(.primary)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func choice(_ choice: AddCardChoice, symbol: String, title: String, detail: String) -> some View {
        Button {
            onChoose(choice)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

extension LocalCard: Identifiable {}

extension LocalCard {
    /// The tile colour, from its `RRGGBB`.
    var tileColour: Color { LocalCard.colour(fromHex: colorHex) }
}

extension Color {
    /// This colour, darkened: the bottom of a card's gradient.
    func mixedWithBlack(_ amount: Double) -> Color {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        let keep = 1 - amount
        return Color(red: r * keep, green: g * keep, blue: b * keep, opacity: a)
    }
}

/// The code type, named for a person. Matched on the Kotlin enum's `name`,
/// as everything else at this boundary is.
func symbologyLabel(_ symbology: Symbology) -> String {
    switch symbology.name {
    case "QR": return L("QR code")
    case "CODE_128": return L("Barcode (Code 128)")
    case "EAN_13": return L("Barcode (EAN-13)")
    case "PDF_417": return L("PDF417")
    case "AZTEC": return L("Aztec code")
    case "DATA_MATRIX": return L("Data Matrix")
    default: return L("Text")
    }
}
