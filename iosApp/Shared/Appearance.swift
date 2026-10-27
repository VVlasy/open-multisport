import SwiftUI

/// The looks the app can wear.
///
/// `.open` is this project's own design, and the default. `.multisport`
/// redraws the card screen the way the official MultiSport app draws it - its
/// colours, its white cards on a pale ground, its dark "Generate QR code"
/// pill, the QR on a page of its own - so a receptionist who knows the
/// official app sees the screen they expect. It is a *look*: the data, the
/// custody rules and the code underneath are the same either way.
///
/// The raw values are the wire form, shared with the Android apps' `AppTheme`.
enum AppTheme: String, CaseIterable, Identifiable {
    case open
    case multisport

    var id: String { rawValue }

    static let `default`: AppTheme = .open
}

/// Where the chosen look is kept, on the iPhone and on the watch alike.
///
/// Same shape as `Localization`: one `UserDefaults` key the views also bind
/// to with `@AppStorage`, a revision the watch bumps so its tree is rebuilt,
/// and one definition compiled into both targets. The watch never chooses;
/// it adopts whatever the phone last said, the way it adopts the phone's
/// language, because one person reads both screens.
enum Appearance {
    /// The `UserDefaults` key, and the `@AppStorage` key the pickers bind to.
    static let key = "appTheme"
    /// Bumped on every change the watch adopts; its root view is keyed on it.
    static let revisionKey = "themeRevision"
    private static let offeredKey = "themeOffered"

    /// The look in force: the explicit choice, else the default.
    static var theme: AppTheme {
        get {
            UserDefaults.standard.string(forKey: key).flatMap(AppTheme.init(rawValue:)) ?? .default
        }
        set {
            let defaults = UserDefaults.standard
            if hasChoice, theme == newValue { return }
            defaults.set(newValue.rawValue, forKey: key)
            defaults.set(defaults.integer(forKey: revisionKey) + 1, forKey: revisionKey)
        }
    }

    /// Whether a look was ever chosen - by the person, or adopted from the phone.
    static var hasChoice: Bool { UserDefaults.standard.string(forKey: key) != nil }

    /// Whether the one-time "switch to the MultiSport look?" question has been
    /// put to the person. Asked once per install, whatever the answer was.
    static var wasOffered: Bool { UserDefaults.standard.bool(forKey: offeredKey) }

    static func markOffered() { UserDefaults.standard.set(true, forKey: offeredKey) }
}

/// The phone's look, riding along with every payload beside `WatchLanguage`.
/// Last in wins; nothing is stamped.
enum WatchTheme {
    static let key = "appTheme"
}

/// The look, for the few views that draw differently rather than merely in
/// other colours.
private struct AppThemeKey: EnvironmentKey {
    static let defaultValue: AppTheme = .default
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}

/// The official app's palette, as sampled from its store listing and its icon.
///
/// Light only: the official app has no dark mode, and a 1:1 look that
/// invented one would not be 1:1. Hex values are what the screenshots give;
/// the decompiled resource dictionary, once in hand, replaces them here and
/// nowhere else. Mirrors `MultisportPalette` in the Android app one for one.
enum MultisportPalette {
    /// The brand blue of the icon and of every link and outline glyph.
    static let blue = rgb(0x285BC4)
    static let blueSoft = rgb(0xE3ECFD)
    /// The pale ground every page sits on.
    static let ground = rgb(0xF8F9FB)
    /// Cards, the top bar, the tab bar.
    static let card = Color.white
    /// The one filled button: the "Generate QR code" pill.
    static let ink = rgb(0x313133)
    /// "Active" and "Verified": a teal, not the brand blue.
    static let teal = rgb(0x00819B)
    static let tealSoft = rgb(0xD6EBF0)
    /// The ring around a card whose identity is still being checked.
    static let amber = rgb(0xF2B300)
    static let text = rgb(0x2F2F31)
    static let textSecondary = rgb(0x6C6A78)
    static let textTertiary = rgb(0xA5A4AC)
    static let hairline = rgb(0xE6E9F0)
    static let red = rgb(0xD93025)

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
