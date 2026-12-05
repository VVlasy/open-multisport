import Foundation
import Shared

/// The person's own cards, and which card opens first, as they travel to the
/// Apple Watch.
///
/// The watch shows the whole wallet now, not only the provider's card, so the
/// cards typed or scanned in on the phone ride along with every payload the
/// phone sends: the card sync, the sign-out, the revoke and the preferences.
/// Each payload carries the wallet as it was when the payload was written,
/// stamped, and the watch keeps only the newest - a retained context replayed
/// at launch must not bring back a card deleted since.
///
/// Plain property-list values rather than Kotlin's JSON: WatchConnectivity
/// carries them as they are, and both Swift ends rebuild the `LocalCard`.
enum WatchWallet {
    static let cardsKey = "walletCards"
    static let defaultKey = "walletDefault"
    static let stampKey = "walletAt"

    /// The fields to add to a payload for the watch.
    static func fields(cards: [LocalCard], defaultCard: String?) -> [String: Any] {
        [
            cardsKey: encode(cards),
            defaultKey: defaultCard ?? "",
            stampKey: Int64(Date().timeIntervalSince1970 * 1000),
        ]
    }

    static func encode(_ cards: [LocalCard]) -> [[String: String]] {
        cards.map { card in
            [
                "id": card.id,
                "name": card.name,
                "payload": card.payload,
                "symbology": card.symbology.name,
                "note": card.note,
                "color": card.colorHex,
            ]
        }
    }

    /// The cards in a payload, or nil when it carries none (an older phone).
    /// A card whose symbology this build does not know is skipped rather than
    /// drawn as something a reader would turn away.
    static func decode(_ value: Any?) -> [LocalCard]? {
        guard let rows = value as? [[String: String]] else { return nil }
        return rows.compactMap { row in
            guard let id = row["id"], let name = row["name"], let payload = row["payload"],
                  let symbology = Symbology.entries.first(where: { $0.name == row["symbology"] }) else {
                return nil
            }
            return LocalCard(
                id: id,
                name: name,
                payload: payload,
                symbology: symbology,
                note: row["note"] ?? "",
                colorHex: row["color"] ?? "",
                createdAtMillis: 0
            )
        }
    }
}

/// Which card opens first: in the app on launch, and on the watch.
///
/// Chosen on the phone in Settings. The watch keeps the copy the phone last
/// sent. Unset, or pointing at a card that has since gone, it falls back to
/// the membership card when there is one, then to the first card of the
/// person's own.
enum DefaultCard {
    static let key = "defaultCard"
    /// The id that stands for the provider's card; own cards use their own id.
    static let membership = "membership"

    static var stored: String? {
        get { UserDefaults.standard.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 } }
        set { UserDefaults.standard.set(newValue ?? "", forKey: key) }
    }

    static func resolve(stored: String?, hasMembership: Bool, localIds: [String]) -> String? {
        if let stored {
            if stored == membership, hasMembership { return membership }
            if localIds.contains(stored) { return stored }
        }
        if hasMembership { return membership }
        return localIds.first
    }
}
