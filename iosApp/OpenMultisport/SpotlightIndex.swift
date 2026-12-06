import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Puts the card into Spotlight, so the app is findable by what people type
/// rather than only by how it is spelled on the home screen.
///
/// Spotlight matches an app's own name by word prefix. This covers the words
/// that have no business being in a name - "card", "gym", "check in", the
/// names of the providers whose cards can live here - and gives the result a
/// useful subtitle.
enum SpotlightIndex {

    private static let identifier = "app.openmultisport.card"
    private static let domain = "card"

    static func index() {
        let attributes = CSSearchableItemAttributeSet(contentType: .content)
        attributes.title = L("Gym card")
        attributes.contentDescription = L("Show your check-in code")
        attributes.keywords = [
            Brand.name.lowercased(), "fitness card", "gym card",
            "card", "check in", "checkin", "qr", "code", "barcode",
            "gym", "fitness", "pool", "swim", "membership",
            "multisport", "multi", "sport",
        ]

        let item = CSSearchableItem(
            uniqueIdentifier: identifier,
            domainIdentifier: domain,
            attributeSet: attributes
        )

        CSSearchableIndex.default().indexSearchableItems([item]) { error in
            if let error {
                print("[spotlight] indexing failed: \(error)")
            }
        }
    }
}
