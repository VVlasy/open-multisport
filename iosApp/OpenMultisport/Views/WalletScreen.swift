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
                        CardStack(tiles: tiles, openCard: openCard, hiddenCard: hiddenCard, onOpen: onOpen, onTileFrame: onTileFrame)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The wallet's bar goes blank while a card's page is over it:
                // two bars drawn through each other was what flickered at
                // the top as a card opened and closed. Its items stay in
                // place, unseen, so the bar keeps its height and the cards
                // under it do not jump.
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
                    .opacity(barShown ? 1 : 0)
                    // On the items alone: on the whole wallet it also faded
                    // the card in as it landed, a blink at the end of the way.
                    .animation(.easeOut(duration: 0.18), value: barShown)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onAdd) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("Add a card"))
                    .opacity(barShown ? 1 : 0)
                    .animation(.easeOut(duration: 0.18), value: barShown)
                    .disabled(!barShown)
                }
            }
        }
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

/// The cards, one under the other. When they all fit on the screen each is
/// shown whole, a gap apart; when they do not, they fan: each sits `peek`
/// lower than the one before and draws over it, so a stack of N shows N-1
/// strips and one whole card.
///
/// Opening a card clears the way the Wallet app does: the tapped card stays
/// where it is to grow out of, and every other card slides down off the
/// bottom of the screen, a beat apart, nearest first; closing brings them
/// back up the same way as the card shrinks into its place.
struct CardStack: View {
    let tiles: [WalletTile]
    var openCard: String?
    var hiddenCard: String?
    let onOpen: (String, CGRect) -> Void
    let onTileFrame: (String, CGRect) -> Void
    /// How far down each card sits from the one before when they fan: the
    /// strip of it that shows.
    static let peek: CGFloat = 76
    /// The space between two cards shown whole.
    static let gap: CGFloat = 14
    /// The width the stack last measured, for the flight to work out the
    /// same layout from.
    @MainActor static var measuredWidth: CGFloat = 358
    /// Far enough down that a card that started at the top is gone too.
    private var screenHeight: CGFloat { UIScreen.main.bounds.height }
    /// The stack's width, measured: a card is as tall as its width makes it.
    @State private var width: CGFloat = 358

    /// ID-1, the size of a bank card - 85.60 by 53.98 mm. The provider's card
    /// art is drawn to it, so anything else either crops it or stretches it.
    static let cardAspect: CGFloat = 85.60 / 53.98

    private var cardHeight: CGFloat { Self.cardHeight(width: width) }

    static func cardHeight(width: CGFloat) -> CGFloat { (width / cardAspect).rounded() }

    /// How far down each card sits from the one before: a whole card and a
    /// gap when every card fits on the screen above the tab bar, else the
    /// fan's strip.
    @MainActor static func step(count: Int, width: CGFloat) -> CGFloat {
        let height = cardHeight(width: width)
        // The screen less the status bar, the wallet's bar and the tab bar.
        let room = UIScreen.main.bounds.height - 300
        let whole = CGFloat(count) * height + CGFloat(max(count - 1, 0)) * gap
        return whole <= room ? height + gap : peek
    }

    /// The part of a card that shows in its place: nil when it shows whole.
    @MainActor static func stripAtHome(index: Int, count: Int) -> CGFloat? {
        guard index < count - 1 else { return nil }
        let step = step(count: count, width: measuredWidth)
        return step >= cardHeight(width: measuredWidth) ? nil : step
    }

    private var step: CGFloat { Self.step(count: tiles.count, width: width) }

    var body: some View {
        ZStack(alignment: .top) {
            let openIndex = tiles.firstIndex { $0.id == openCard }
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                let away = openIndex != nil && index != openIndex
                // Nearest the opened card moves first, the rest a beat after.
                let distance = openIndex.map { abs(index - $0) } ?? 0
                WalletCard(tile: tile, height: cardHeight, onTap: { onOpen(tile.id, $0) }, onFrame: { onTileFrame(tile.id, $0) })
                    .opacity(tile.id == hiddenCard ? 0 : 1)
                    .offset(y: step * CGFloat(index) + (away ? screenHeight : 0))
                    .animation(Self.slide.delay(0.025 * Double(max(distance - 1, 0))), value: openCard)
                    .zIndex(Double(index))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight + step * CGFloat(max(tiles.count - 1, 0)), alignment: .top)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) {
            width = $0
            Self.measuredWidth = $0
        }
    }

    /// The same quick, unbouncing spring the card itself opens on.
    private static let slide = Animation.spring(response: 0.42, dampingFraction: 1)
}

/// A tile in the stack: the card's face, tappable, with a shadow under it.
private struct WalletCard: View {
    let tile: WalletTile
    let height: CGFloat
    let onTap: (CGRect) -> Void
    let onFrame: (CGRect) -> Void
    @State private var frame: CGRect = .zero

    var body: some View {
        Button { onTap(frame) } label: {
            WalletCardFace(tile: tile)
                .frame(height: height)
                .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
            frame = $0
            onFrame($0)
        }
    }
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
