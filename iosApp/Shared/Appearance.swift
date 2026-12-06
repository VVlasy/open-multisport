import SwiftUI

/// The two warning colours the MultiSport page shares with the official app:
/// the ring and chip of a card whose photo is still being checked, and those
/// of a refused or expired one. Mirrors `MultisportPalette` in the Android app.
enum MultisportPalette {
    static let amber = rgb(0xF2B300)
    static let red = rgb(0xD93025)

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
