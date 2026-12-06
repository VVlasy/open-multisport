import Shared
import SwiftUI
import UIKit

// The developer's debug report: a text file saying what the app is, what
// state each card is in and which server calls it made lately, to hand to
// whoever is helping with a fault. The text itself is built in the shared
// core (`DebugReport`), so Android's says the same; this gathers the iPhone's
// facts for it and shares the file.
//
// It carries no token, password, name, card or member number: server answers
// are given by field name and kind only. The one free text in it is an error
// message, as the app showed it.

enum DebugExport {

    /// Server calls are noted only while the developer settings are on.
    static func syncTracing() {
        ApiTrace.shared.enabled = UserDefaults.standard.bool(forKey: "developerMode")
    }

    /// Writes the report to a temporary file and returns it.
    @MainActor
    static func write(model: CardModel) throws -> URL {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let text = DebugReport.shared.build(
            title: "Fitnesska debug report (iPhone)",
            nowMillis: now,
            facts: facts(model: model).map { KotlinPair(first: $0.0 as NSString, second: $0.1 as NSString) },
            cards: ProviderChoice.allCases.map { summary(of: $0, model: model, now: now) }
        )
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted).dateTimeSeparator(.standard))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fitnesska-debug-\(stamp).txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @MainActor
    private static func facts(model: CardModel) -> [(String, String)] {
        let bundle = Bundle.main.infoDictionary
        let version = bundle?["CFBundleShortVersionString"] as? String ?? "?"
        let build = bundle?["CFBundleVersion"] as? String ?? "?"
        let device = CoreEnvironment.deviceInfo
        return [
            ("Time", Date().formatted(.iso8601)),
            ("Version", "\(version) (\(build))"),
            ("System", "iOS \(device.osVersionNumber)"),
            ("Device", device.phoneModel),
            ("Language", "\(Bundle.main.preferredLocalizations.first ?? "?") (system \(Locale.preferredLanguages.first ?? "?"))"),
            ("Region", CoreEnvironment.region ?? "none"),
            ("Live account", CoreEnvironment.provider.rawValue),
            ("Accounts kept apart", String(CoreEnvironment.keepsAccountsApart)),
            ("Login device mode", CoreEnvironment.loginDeviceMode),
            ("Look", UserDefaults.standard.string(forKey: Appearance.key) ?? "default"),
            ("Own cards", String(model.localCards.count)),
            ("Review mode", String(CoreEnvironment.isReviewMode)),
        ]
    }

    @MainActor
    private static func summary(of type: ProviderChoice, model: CardModel, now: Int64) -> String {
        let live = type == CoreEnvironment.provider
        let backend = CoreEnvironment.backend(for: type)
        return DebugReport.shared.summary(
            label: "\(type.displayName) (\(backend.rawValue) backend\(live ? ", live account" : ""))",
            signedIn: live ? model.isSignedIn : CoreEnvironment.isSignedIn(type),
            status: live ? describe(model.status) : "not the live account - read from storage",
            snapshot: live ? model.snapshot : CoreEnvironment.storedSnapshot(for: type),
            nowMillis: now
        )
    }

    private static func describe(_ status: CardModel.Status) -> String {
        switch status {
        case .idle: return "idle"
        case .loading: return "loading"
        case .ready: return "ready"
        case .needsSignIn: return "needs sign-in"
        case .offline(let message): return "offline: \(message)"
        case .failed(let message): return "failed: \(message)"
        }
    }
}

/// The file on its way out, for `sheet(item:)`.
struct DebugReportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet: Save to Files, AirDrop, Mail and the rest.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
