import Foundation
import Shared

/// Chooses the provider and builds the client both apps use.
///
/// `DemoProvider` is the default so the app runs, and the watch can be
/// developed and demoed, before the real API has been captured. Switch to
/// `.multisport` once `MultisportEndpoints` is filled in - see docs/SNIFFING.md.
enum ProviderChoice: String, CaseIterable {
    case demo
    case multisportSeed
    case multisport

    var displayName: String {
        switch self {
        case .demo: return "Demo"
        case .multisportSeed: return "MultiSport (seeded)"
        case .multisport: return "MultiSport"
        }
    }
}

/// Your own card values, entered on-device (Settings) and stored locally.
///
/// These identify your MultiSport card, so they are never committed: they live
/// only in this install's `UserDefaults`. `SeededMultisportProvider` turns them
/// into a real, scannable check-in code with no backend - see docs/WATCH.md.
struct SeedCard {
    var cardServiceId: Int
    var installationId: String
    var countryCode: String
    var countryWindId: Int
    var holderName: String
    var displayNumber: String

    var isComplete: Bool { cardServiceId > 0 && !installationId.isEmpty }

    static var current: SeedCard {
        let d = UserDefaults.standard
        return SeedCard(
            cardServiceId: d.integer(forKey: "seed.cardServiceId"),
            installationId: d.string(forKey: "seed.installationId") ?? "",
            countryCode: d.string(forKey: "seed.countryCode") ?? "cz",
            countryWindId: d.object(forKey: "seed.countryWindId") == nil ? 1 : d.integer(forKey: "seed.countryWindId"),
            holderName: d.string(forKey: "seed.holderName") ?? "",
            displayNumber: d.string(forKey: "seed.displayNumber") ?? ""
        )
    }

    func save() {
        let d = UserDefaults.standard
        d.set(cardServiceId, forKey: "seed.cardServiceId")
        d.set(installationId, forKey: "seed.installationId")
        d.set(countryCode, forKey: "seed.countryCode")
        d.set(countryWindId, forKey: "seed.countryWindId")
        d.set(holderName, forKey: "seed.holderName")
        d.set(displayNumber, forKey: "seed.displayNumber")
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
        case .multisportSeed:
            let seed = SeedCard.current
            sportsProvider = SeededMultisportProvider(
                cardServiceId: Int32(seed.cardServiceId),
                installationId: seed.installationId,
                countryCode: seed.countryCode,
                countryWindId: Int32(seed.countryWindId),
                holderName: seed.holderName.isEmpty ? nil : seed.holderName,
                cardDisplayNumber: seed.displayNumber.isEmpty ? nil : seed.displayNumber,
                planName: nil,
                clock: SystemClock.shared
            )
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
