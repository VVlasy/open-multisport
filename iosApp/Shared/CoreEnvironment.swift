import Foundation
import Shared

/// Chooses the provider and builds the client both apps use.
///
/// `DemoProvider` is the default so the app runs, and the watch can be
/// developed and demoed, before the real API has been captured. Switch to
/// `.multisport` once `MultisportEndpoints` is filled in - see docs/SNIFFING.md.
enum ProviderChoice: String, CaseIterable {
    case demo
    case multisport

    var displayName: String {
        switch self {
        case .demo: return "Demo"
        case .multisport: return "MultiSport"
        }
    }
}

enum CoreEnvironment {

    /// Change this (or the stored preference) once the API is mapped.
    static var provider: ProviderChoice {
        get {
            guard let raw = UserDefaults.standard.string(forKey: "provider"),
                  let choice = ProviderChoice(rawValue: raw) else { return .demo }
            return choice
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "provider") }
    }

    static func makeClient() -> OpenMultisportClient {
        let sportsProvider: SportsProvider
        switch provider {
        case .demo:
            sportsProvider = DemoProvider(clock: SystemClock.shared)
        case .multisport:
            sportsProvider = MultisportProvider(
                endpoints: MultisportEndpoints.companion.NOT_YET_CAPTURED,
                api: ApiClient(
                    baseUrl: MultisportEndpoints.companion.NOT_YET_CAPTURED.baseUrl,
                    userAgent: MultisportEndpoints.companion.NOT_YET_CAPTURED.userAgent,
                    staticHeaders: [:],
                    enableLogging: false,
                    timeoutMillis: 20_000,
                    client: nil
                ),
                clock: SystemClock.shared
            )
        }
        return OpenMultisportClient(
            provider: sportsProvider,
            secureStore: KeychainSecureStore(),
            clock: SystemClock.shared
        )
    }

    /// A stable per-install identifier, for APIs that bind a token to a device.
    static var deviceId: String {
        if let existing = UserDefaults.standard.string(forKey: "deviceId") { return existing }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: "deviceId")
        return generated
    }
}
