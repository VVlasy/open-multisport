import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Puts the card into Spotlight, so the app is findable by what people type
/// rather than only by how it is spelled on the home screen.
///
/// Spotlight matches an app's own name by word prefix. Splitting the display
/// name into "Open Multisport" is what makes "multi" and "multisport" find it
/// at all; this covers the words that have no business being in a name -
/// "card", "gym", "check in" - and gives the result a useful subtitle.
enum SpotlightIndex {

    private static let identifier = "app.openmultisport.card"
    private static let domain = "card"

    static func index() {
        let attributes = CSSearchableItemAttributeSet(contentType: .content)
        attributes.title = L("Multisport card")
        attributes.contentDescription = L("Show your check-in code")
        attributes.keywords = [
            "multisport", "multi", "sport", "openmultisport",
            "card", "check in", "checkin", "qr", "code",
            "gym", "fitness", "pool", "swim",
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
