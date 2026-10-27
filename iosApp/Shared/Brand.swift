import Foundation

/// What the app calls itself on its own screens.
///
/// One source: `brand.properties` at the repository root, which
/// `scripts/gen-xcode.sh` turns into `Brand.xcconfig`, which the targets'
/// Info.plists read as `OMBrandName`. Nothing in Swift spells the name out,
/// so renaming the app is an edit to that one properties file. The fallback
/// is only for a build that skipped the generator.
///
/// Compiled into the phone app, the watch app and the complication alike:
/// this file has no dependency on the shared framework, which the
/// complication does not link.
enum Brand {
    static let name: String =
        (Bundle.main.object(forInfoDictionaryKey: "OMBrandName") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "FitnessCard"

    /// The name as the home screen shows it, with the space.
    static let displayName: String =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? name
}
