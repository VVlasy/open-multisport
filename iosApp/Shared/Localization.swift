import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// The languages the app is translated into.
///
/// One per MultiSport region, plus English. The region list is the source: a
/// country the backend serves is a country whose members read that language,
/// and a language with no region behind it would be a translation nobody asked
/// for.
struct AppLanguage: Identifiable, Hashable {
    /// ISO code, and the name of the `.lproj` it resolves to.
    let code: String
    /// The language's name *in that language* - the only form a person looking
    /// for their own language can be relied on to recognise.
    let endonym: String

    var id: String { code }

    static let english = AppLanguage(code: "en", endonym: "English")

    static let all: [AppLanguage] = [
        english,
        AppLanguage(code: "cs", endonym: "Čeština"),
        AppLanguage(code: "sk", endonym: "Slovenčina"),
        AppLanguage(code: "bg", endonym: "Български"),
        AppLanguage(code: "hr", endonym: "Hrvatski"),
        AppLanguage(code: "tr", endonym: "Türkçe"),
    ]

    static func named(_ code: String?) -> AppLanguage? {
        guard let code else { return nil }
        return all.first { $0.code == code }
    }
}

/// Resolves strings against the chosen language rather than the phone's.
///
/// Subclassing `Bundle` and swapping the class of `Bundle.main` is the one way
/// to reach *every* lookup - `Text`, `String(localized:)`, and anything UIKit
/// resolves on the app's behalf - from a single switch, without threading a
/// bundle through every call site. Nothing else about the main bundle changes.
private final class LocalizedBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        guard let chosen = Localization.chosenBundle else {
            return super.localizedString(forKey: key, value: value, table: tableName)
        }
        return chosen.localizedString(forKey: key, value: value, table: tableName)
    }
}

enum Localization {
    fileprivate static var chosenBundle: Bundle?

    /// The bundle `L(_:)` reads from. `Text` follows the class swap on
    /// `Bundle.main`; `String(localized:)` does not - it loads its string
    /// tables itself - so string-typed UI text resolves through this instead.
    static var stringsBundle: Bundle { chosenBundle ?? .main }
    private static var didSwapClass = false

    /// The user's explicit choice, or nil to follow the phone.
    static var preference: String? {
        get { UserDefaults.standard.string(forKey: "appLanguage") }
        set { UserDefaults.standard.set(newValue, forKey: "appLanguage") }
    }

    /// What the app is actually speaking: the choice, else the phone's language
    /// if the app has it, else English.
    static var effective: AppLanguage {
        AppLanguage.named(preference) ?? phoneLanguage ?? .english
    }

    /// The phone's own language, when the app is translated into it.
    static var phoneLanguage: AppLanguage? {
        for preferred in Locale.preferredLanguages {
            let code = String(preferred.prefix(2))
            if let match = AppLanguage.named(code) { return match }
        }
        return nil
    }

    /// Applies the effective language. Call before the first view is built, and
    /// again whenever the choice changes.
    static func apply() {
        if !didSwapClass {
            object_setClass(Bundle.main, LocalizedBundle.self)
            didSwapClass = true
        }
        let code = effective.code
        chosenBundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    /// For `.environment(\.locale, …)`, so SwiftUI's own formatting - dates,
    /// numbers, plurals - follows the same choice the strings do.
    static var locale: Locale { Locale(identifier: effective.code) }

    /// The language a region's members are most likely to want, when the app
    /// has it. Driven by the region list's own `lang`, not a second table.
    static func language(forRegion code: String) -> AppLanguage? {
        guard let region = CoreEnvironment.regions.first(where: { $0.code == code }) else { return nil }
        return AppLanguage.named(region.lang)
    }
}

/// The string-typed twin of a localized `Text`.
///
/// `String(localized:)` without a bundle resolves against the phone's language,
/// not the app's chosen one - it reads the tables directly and never calls the
/// swapped `Bundle.main.localizedString`. Every user-facing `String` in the app
/// goes through here so the Language setting reaches all of it.
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: Localization.stringsBundle)
}
