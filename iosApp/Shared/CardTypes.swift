import Foundation
import Shared
import SwiftUI

/// How a kind of card gets into the wallet, and so what it can do there.
enum CardOrigin: Equatable {
    /// An account with a service: signed in to, its card comes from the
    /// service's server with a live code, a photo and a plan, and the watch
    /// mirrors it. Backed by a `SportsProvider` in the shared Kotlin core;
    /// the choice says which one.
    case account(ProviderChoice)
    /// A code printed on a card, added by the person - read off a photo or
    /// typed in - and kept on the device. Fixed, so it never needs a network.
    case staticCode
}

/// One kind of card the wallet knows.
///
/// The card system's single list of what it can hold. The wallet, Add a card,
/// the default-card setting and the watch's list ask this registry what
/// exists and how to show it, rather than knowing about MultiSport by name -
/// so another service is another `CardType` here (and, for an account, its
/// `SportsProvider` adapter in the shared core), not edits across screens.
struct CardType: Identifiable, Equatable {
    /// Stable: it is what the default-card setting stores and what the watch
    /// is sent, so it must not change once shipped.
    let id: String
    let name: String
    /// The type's icon in the asset catalogue, once it has one. Until then,
    /// `symbol` stands in.
    let iconAsset: String?
    let symbol: String
    let origin: CardOrigin
    /// A picture of the card bundled with the app, for a service that sends
    /// none of its own.
    var artAsset: String? = nil
    /// Whether the member changes their photo for this card through the
    /// app. One where they cannot has no photo section in its settings.
    var hasMemberPhoto: Bool = true
    /// Whether the service ties the card to one device, which then has to
    /// claim it. One that does not has no registration to show in Settings.
    var hasDeviceRegistration: Bool = true

    /// What Add a card says under the name.
    var addDetail: String {
        isAccount
            ? L("Sign in with your \(name) account. The card then works on your watch too.")
            : L("Any card with a QR code or barcode on it.")
    }

    var isAccount: Bool {
        if case .account = origin { return true }
        return false
    }

    /// The icon, from the asset catalogue when the type has one. The phone's
    /// catalogue only: the watch names cards but draws no type icons.
    var icon: Image {
        if let iconAsset { return Image(iconAsset) }
        return Image(systemName: symbol)
    }

    /// The type's mark at a given size: its own icon, rounded like an app
    /// icon, or the stand-in symbol on an accent tile.
    func badge(size: CGFloat) -> some View {
        Group {
            if iconAsset != nil {
                icon.resizable().interpolation(.high).scaledToFit()
            } else {
                icon
                    .font(.system(size: size * 0.5))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Color.accentColor)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

enum CardTypes {

    static var multisport: CardType { CardType(
        id: "multisport",
        name: "MultiSport",
        iconAsset: "CardTypeMultisport",
        symbol: "figure.run",
        origin: .account(.multisport)
    ) }

    static var maxfitness: CardType { CardType(
        id: "maxfitness",
        name: "Max Fitness",
        iconAsset: "CardTypeMaxfitness",
        symbol: "dumbbell.fill",
        origin: .account(.maxfitness),
        artAsset: "CardArtMaxfitness",
        hasMemberPhoto: false,
        hasDeviceRegistration: false
    ) }

    /// Any card with a fixed QR code or barcode on it. Computed, like the
    /// others, so its name follows a change of the app's language.
    static var other: CardType { CardType(
        id: "other",
        name: L("Other card"),
        iconAsset: nil,
        symbol: "qrcode",
        origin: .staticCode
    ) }

    /// Every account service, in the order Add a card offers them.
    static var accounts: [CardType] { ProviderChoice.allCases.map(type(for:)) }

    /// What Add a card offers, in order: the services by name, then Other.
    static var addable: [CardType] { accounts + [other] }

    /// The account type behind the provider in use.
    static var account: CardType { type(for: CoreEnvironment.provider) }

    /// A type by its id, as stored for the default card or sent to the watch.
    static func type(id: String) -> CardType? {
        [multisport, maxfitness, other].first { $0.id == id }
    }

    static func type(for provider: ProviderChoice) -> CardType {
        switch provider {
        case .multisport: return multisport
        case .maxfitness: return maxfitness
        }
    }
}

/// One card in the wallet, whatever its type: what every screen that lists
/// cards draws from.
struct WalletEntry: Identifiable {
    /// An account card's type id; a static card's own id.
    let id: String
    let type: CardType
    let title: String
    let subtitle: String
    /// The plan alone, for a face that already shows whose card it is.
    let plan: String
    /// A short state worth showing beside the plan - active, suspended.
    let status: String?
    /// The service's own picture of the card, when it supplies one.
    let art: URL?
    /// The bundled picture of the card, for a service that supplies none.
    var artAsset: String? = nil
    /// The tile colour, as `RRGGBB`, for a card with no art.
    let colorHex: String?
    /// The card itself, for a static one.
    let local: LocalCard?
}

extension CardModel {

    /// Every card on this phone, account cards first, in the order the
    /// wallet stacks them.
    var walletEntries: [WalletEntry] {
        var entries: [WalletEntry] = []
        // Every account signed in, in the registry's order - the live one
        // with its live card, the others with the card they last showed.
        for provider in ProviderChoice.allCases {
            if provider == CoreEnvironment.provider {
                if isSignedIn {
                    entries.append(accountEntry(CardTypes.type(for: provider), snapshot: snapshot, status: accountStatus))
                }
            } else if otherAccounts.contains(provider) {
                let other = otherSnapshots[provider]
                entries.append(accountEntry(CardTypes.type(for: provider), snapshot: other, status: Self.statusLabel(other)))
            }
        }
        for card in localCards {
            entries.append(
                WalletEntry(
                    id: card.id,
                    type: CardTypes.other,
                    title: card.name,
                    subtitle: card.note,
                    plan: "",
                    status: nil,
                    art: nil,
                    colorHex: card.colorHex,
                    local: card
                )
            )
        }
        // The order the person has dragged them into, where they have; a
        // card they have not placed keeps its place after the ones they have.
        let order = Self.walletOrder
        guard !order.isEmpty else { return entries }
        return entries.enumerated()
            .sorted { a, b in
                let ra = order.firstIndex(of: a.element.id) ?? Int.max
                let rb = order.firstIndex(of: b.element.id) ?? Int.max
                return ra != rb ? ra < rb : a.offset < b.offset
            }
            .map(\.element)
    }

    private static let walletOrderKey = "walletOrder"

    /// The cards' ids in the order the person put them in the wallet.
    static var walletOrder: [String] {
        UserDefaults.standard.stringArray(forKey: walletOrderKey) ?? []
    }

    /// Moves a card to `index` in the wallet, and keeps the order.
    func moveWalletCard(_ id: String, to index: Int) {
        var ids = walletEntries.map(\.id)
        guard let from = ids.firstIndex(of: id) else { return }
        ids.remove(at: from)
        ids.insert(id, at: min(max(index, 0), ids.count))
        objectWillChange.send()
        UserDefaults.standard.set(ids, forKey: Self.walletOrderKey)
    }

    private func accountEntry(_ type: CardType, snapshot: CardSnapshot?, status: String?) -> WalletEntry {
        let card = snapshot?.card
        let holder = card?.holderName ?? ""
        return WalletEntry(
            id: type.id,
            type: type,
            title: holder.isEmpty ? L("Membership card") : holder,
            subtitle: [type.name, card?.planName ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
            plan: card?.planName ?? "",
            status: status,
            art: card?.imageUrl.flatMap(URL.init(string:)),
            artAsset: card?.imageUrl == nil ? type.artAsset : nil,
            colorHex: nil,
            local: nil
        )
    }

    private static func statusLabel(_ snapshot: CardSnapshot?) -> String? {
        switch snapshot?.card.status.name {
        case "ACTIVE": return L("Active")
        case "SUSPENDED": return L("Suspended")
        case "EXPIRED": return L("Expired")
        default: return nil
        }
    }

    private var accountStatus: String? {
        if needsCardSetup { return L("Not set up") }
        switch snapshot?.card.status.name {
        case "ACTIVE": return L("Active")
        case "SUSPENDED": return L("Suspended")
        case "EXPIRED": return L("Expired")
        default: return nil
        }
    }
}
