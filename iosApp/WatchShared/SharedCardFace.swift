import Foundation
import UIKit

/// The little the watch-face complication is allowed to know about the card,
/// handed across the App Group the watch app and the widget share.
///
/// The widget extension is its own process with its own container; without a
/// shared group it can read nothing, which is why the complication showed only
/// a logo. The watch app writes a small summary here whenever the card changes,
/// and clears it on sign-out. Only the masked number reaches the face - never
/// the check-in code, which is the one thing worth keeping off a screen anyone
/// can read over your shoulder.
enum SharedCardFace {
    static let groupID = "group.app.openmultisport"

    struct Summary: Codable {
        var hasCard: Bool
        var number: String
        var plan: String
        var active: Bool
    }

    private static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }
    private static var jsonURL: URL? { container?.appendingPathComponent("cardface.json") }
    private static var artURL: URL? { container?.appendingPathComponent("cardart.png") }

    static func write(_ summary: Summary, art: UIImage?) {
        guard let jsonURL else { return }
        if let data = try? JSONEncoder().encode(summary) { try? data.write(to: jsonURL) }
        if let artURL {
            if let art, let png = art.pngData() { try? png.write(to: artURL) }
            else { try? FileManager.default.removeItem(at: artURL) }
        }
    }

    static func clear() {
        if let jsonURL { try? FileManager.default.removeItem(at: jsonURL) }
        if let artURL { try? FileManager.default.removeItem(at: artURL) }
    }

    static func read() -> (summary: Summary, art: UIImage?)? {
        guard let jsonURL,
              let data = try? Data(contentsOf: jsonURL),
              let summary = try? JSONDecoder().decode(Summary.self, from: data)
        else { return nil }
        let art = artURL
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { UIImage(data: $0) }
        return (summary, art)
    }

    /// The number, shortened to a dot group plus the last four - all a face
    /// needs, and all it should show.
    static func shortNumber(_ full: String) -> String {
        let digits = full.filter(\.isNumber)
        guard digits.count >= 4 else { return full }
        return "•••• " + String(digits.suffix(4))
    }
}
