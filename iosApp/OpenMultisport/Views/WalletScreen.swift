import Shared
import SwiftUI

/// How a card can be added. The chooser offers these; the root acts on the choice.
enum AddCardChoice: Identifiable {
    case scan, manual, membership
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
    var onOpenMembership: () -> Void
    var onOpenLocal: (LocalCard) -> Void
    var onAdd: () -> Void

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
                        CardStack(tiles: tiles)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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
                    Button(action: onAdd) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("Add a card"))
                }
            }
        }
    }

    private var tiles: [WalletTile] {
        var tiles: [WalletTile] = []
        if model.isSignedIn {
            let card = model.snapshot?.card
            let providerName = CoreEnvironment.provider.displayName
            let holder = card?.holderName ?? ""
            tiles.append(
                WalletTile(
                    id: "membership",
                    colour: Color("AccentColor"),
                    symbol: "creditcard",
                    // The provider's own card art, downloaded with the card:
                    // the tile wears the card it opens.
                    art: card?.imageUrl.flatMap(URL.init(string:)),
                    title: holder.isEmpty ? L("Membership card") : holder,
                    subtitle: [providerName, card?.planName ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                    trailing: membershipTrailing,
                    onTap: onOpenMembership
                )
            )
        }
        for card in model.localCards {
            tiles.append(
                WalletTile(
                    id: card.id,
                    colour: card.tileColour,
                    symbol: CodeRenderer.isLinear(card.symbology.name) ? "barcode" : "qrcode",
                    art: nil,
                    title: card.name,
                    subtitle: card.note.isEmpty ? symbologyLabel(card.symbology) : card.note,
                    trailing: nil,
                    onTap: { onOpenLocal(card) }
                )
            )
        }
        return tiles
    }

    private var membershipTrailing: String? {
        if model.needsCardSetup { return L("Not set up") }
        switch model.snapshot?.card.status.name {
        case "ACTIVE": return L("Active")
        case "SUSPENDED": return L("Suspended")
        case "EXPIRED": return L("Expired")
        default: return nil
        }
    }
}

/// One card in the stack.
private struct WalletTile: Identifiable {
    let id: String
    let colour: Color
    let symbol: String
    let art: URL?
    let title: String
    let subtitle: String
    let trailing: String?
    let onTap: () -> Void
}

/// The fan. Each card sits `peek` lower than the one before and draws over
/// it, so a stack of N shows N-1 strips and one whole card. The stack is a
/// table of contents, not a place to read a code from.
private struct CardStack: View {
    let tiles: [WalletTile]
    private let peek: CGFloat = 76
    private let cardHeight: CGFloat = 208

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                WalletCard(tile: tile, height: cardHeight)
                    .offset(y: peek * CGFloat(index))
                    .zIndex(Double(index))
            }
        }
        .frame(height: cardHeight + peek * CGFloat(max(tiles.count - 1, 0)), alignment: .top)
    }
}

/// A card drawn the size of a card. The name and glyph sit in the top strip,
/// the only part that stays visible under the next card down; what is below
/// the strip is seen only on the last card, so it carries nothing that matters.
private struct WalletCard: View {
    let tile: WalletTile
    let height: CGFloat

    var body: some View {
        Button(action: tile.onTap) {
            VStack(alignment: .leading) {
                HStack(spacing: 12) {
                    // A card with art of its own is that art, edge to edge
                    // (see the background); the glyph is for the ones without.
                    if tile.art == nil {
                        glyph
                    }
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
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height)
            .foregroundStyle(.white)
            .background {
                let gradient = LinearGradient(
                    colors: [tile.colour, tile.colour.mixedWithBlack(0.28)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                if let art = tile.art {
                    // The provider's card picture across the whole card, the
                    // way the card itself looks. A shade top and bottom keeps
                    // the white name and plan readable on any artwork.
                    CachedRemoteImage(url: art, contentMode: .fill) { gradient }
                        .overlay(
                            LinearGradient(
                                stops: [
                                    .init(color: .black.opacity(0.5), location: 0),
                                    .init(color: .black.opacity(0), location: 0.4),
                                    .init(color: .black.opacity(0), location: 0.6),
                                    .init(color: .black.opacity(0.5), location: 1),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                } else {
                    gradient
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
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

/// The three ways in, as a sheet. The membership option names the provider,
/// because the person has to know which account to sign in with - and says
/// in the same breath that this app is not that provider's.
struct AddCardChooser: View {
    var providerName: String
    var offerMembership: Bool
    var onChoose: (AddCardChoice) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    choice(.scan, symbol: "camera.viewfinder", title: L("Read it from a photo"),
                           detail: L("Photograph the QR code or barcode on the card, or pick a screenshot of it."))
                    choice(.manual, symbol: "keyboard", title: L("Enter the code by hand"),
                           detail: L("Type the number or text printed under the barcode."))
                }
                if offerMembership {
                    Section {
                        choice(.membership, symbol: "person.crop.circle.badge.checkmark",
                               title: L("Membership card from \(providerName)"),
                               detail: L("Sign in with your \(providerName) account. The card then works on your watch too."))
                    } footer: {
                        Text("\(Brand.name) is not affiliated with \(providerName). \(providerName) is a trademark of its owner.")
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
