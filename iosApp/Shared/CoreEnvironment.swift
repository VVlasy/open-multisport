import Foundation
import Shared
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// The account services a card can come from - one card type each - and so
/// the client both apps build.
///
/// Whether a type talks to its real server or to the built-in demo is a
/// separate, per-type developer setting: see `CardBackend`.
enum ProviderChoice: String, CaseIterable {
    case multisport
    case maxfitness

    var displayName: String {
        switch self {
        case .multisport: return "MultiSport"
        case .maxfitness: return "Max Fitness"
        }
    }

    /// True when adding this card needs a region picked first. MultiSport's API
    /// paths carry a country; Max Fitness and Demo have none, so they sign in
    /// straight away.
    var needsRegion: Bool { self == .multisport }
}

/// Which server a card type talks to: its own, or the demo built into the
/// app, which plays every state the real one can put the app in.
enum CardBackend: String, CaseIterable {
    case live
    case demo

    var displayName: String {
        switch self {
        case .live: return L("Live")
        case .demo: return L("Demo")
        }
    }
}

enum CoreEnvironment {

    /// The account card in use: one account at a time for now.
    static var provider: ProviderChoice {
        get {
            guard let raw = UserDefaults.standard.string(forKey: "provider") else { return .multisport }
            if let choice = ProviderChoice(rawValue: raw) { return choice }
            // "demo" was a provider of its own before the backend became a
            // per-type setting: it was MultiSport-shaped, so it becomes
            // MultiSport on the demo backend, keeping its signed-in account.
            if raw == "demo" {
                UserDefaults.standard.set(ProviderChoice.multisport.rawValue, forKey: "provider")
                setBackend(.demo, for: .multisport)
            }
            return .multisport
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "provider") }
    }

    /// Live or demo, per card type, so MultiSport can stay on the demo while
    /// Max Fitness talks to its real server, say. Live unless changed in the
    /// developer settings.
    static func backend(for type: ProviderChoice) -> CardBackend {
        UserDefaults.standard.string(forKey: "backend.\(type.rawValue)").flatMap(CardBackend.init) ?? .live
    }

    static func setBackend(_ backend: CardBackend, for type: ProviderChoice) {
        UserDefaults.standard.set(backend.rawValue, forKey: "backend.\(type.rawValue)")
    }

    /// The account card in use is on the demo backend.
    static var isDemo: Bool { backend(for: provider) == .demo }

    /// Where a type's account is kept, per backend, so a demo sign-in sits
    /// beside the real one and switching back finds the real one still there.
    /// MultiSport's demo keeps "demo", the namespace the demo had as a
    /// provider of its own.
    static func storageId(for type: ProviderChoice, backend: CardBackend) -> String {
        let id = CardTypes.type(for: type).id
        switch backend {
        case .live: return id
        case .demo: return type == .multisport ? "demo" : "\(id)-demo"
        }
    }

    /// True once the store keeps each account under its own namespace - see
    /// `ProviderStorage`. Until the one-time move has happened (or while it
    /// keeps failing) there is a single account in the old, shared layout,
    /// and opening another type would move that account under it - so no
    /// second account is offered until this holds.
    static var keepsAccountsApart: Bool {
        KeychainSecureStore().read(key: ProviderStorage.shared.LAYOUT_KEY) == ProviderStorage.shared.LAYOUT_PER_PROVIDER
    }

    /// Whether a type has an account signed in on its current backend, read
    /// from its own namespace without building a client for it.
    static func isSignedIn(_ type: ProviderChoice) -> Bool {
        let key = ProviderStorage.shared.scopedKey(
            providerId: storageId(for: type, backend: backend(for: type)),
            key: StoreKeys.shared.SESSION
        )
        return KeychainSecureStore().read(key: key) != nil
    }

    /// The card a type's account last showed, cached in its own namespace:
    /// what the wallet draws for an account that is not the one in use.
    static func storedSnapshot(for type: ProviderChoice) -> CardSnapshot? {
        let key = ProviderStorage.shared.scopedKey(
            providerId: storageId(for: type, backend: backend(for: type)),
            key: StoreKeys.shared.SNAPSHOT
        )
        return KeychainSecureStore().read(key: key).flatMap { SnapshotCodec.shared.decode(text: $0) }
    }

    /// Every namespace any type's account can be kept under.
    static var allStorageIds: [String] {
        ProviderChoice.allCases.flatMap { type in CardBackend.allCases.map { storageId(for: type, backend: $0) } }
    }

    /// The MultiSport region (country) the user picked. Nil until first launch.
    ///
    /// It sets the `country`/`lang` path segments and the login `country_code`,
    /// so it must match the account's country. The check-in code itself adapts
    /// per account from the card's own tenant country, but the API paths do not.
    static var region: String? {
        get { UserDefaults.standard.string(forKey: "region") }
        set { UserDefaults.standard.set(newValue, forKey: "region") }
    }

    // MARK: - App Review access

    /// The credentials App Review signs in with. Entering exactly these on the
    /// sign-in screen quietly switches the app to its own Demo backend, so a
    /// reviewer can walk the entire flow - SMS, photo, the card on the watch -
    /// without a real membership account or a real SMS. Put these in App Store
    /// Connect under App Review Information.
    static let reviewEmail = "appreview@openmultisport.app"
    static let reviewPassword = "Turnstile-9241"

    static func isReviewLogin(email: String, password: String) -> Bool {
        email.caseInsensitiveCompare(reviewEmail) == .orderedSame && password == reviewPassword
    }

    /// True while the app is standing in the Demo backend for App Review.
    /// App Review uses MultiSport on the demo backend.
    ///
    /// It is Demo underneath, but must not *look* like the developer demo: no
    /// "the code is 123456" hints, no demo callouts. This flag is what the
    /// setup screen reads to keep the reviewer's flow looking like production.
    static var isReviewMode: Bool {
        get { UserDefaults.standard.bool(forKey: "reviewMode") }
        set { UserDefaults.standard.set(newValue, forKey: "reviewMode") }
    }

    /// The regions the app supports, from the shared core (single source).
    static var regions: [MultisportRegion] { MultisportEndpoints.companion.REGIONS }

    private static let clientLock = NSLock()
    private static var cachedClient: OpenMultisportClient?

    /// The one client for the process.
    ///
    /// Sharing it is what lets the app work with no UI on screen: iOS launches
    /// the app in the background to deliver a WatchConnectivity payload, and
    /// that launch never builds a SwiftUI scene, so there is no `CardModel` to
    /// ask. The connectivity layer reaches for this instead, and when the UI is
    /// up both look at the same session, server-time offset and cached snapshot
    /// rather than two clients quietly disagreeing.
    static var client: OpenMultisportClient {
        clientLock.lock()
        defer { clientLock.unlock() }
        if let cachedClient { return cachedClient }
        let created = makeClient()
        cachedClient = created
        return created
    }

    /// Rebuilds the shared client - after switching provider in Settings, say.
    @discardableResult
    static func rebuildClient() -> OpenMultisportClient {
        clientLock.lock()
        defer { clientLock.unlock() }
        let created = makeClient()
        cachedClient = created
        return created
    }

    /// The service behind a card type, on the backend chosen for it - Live
    /// or Demo. The live account's client is built on it; a map asks any
    /// type's for its places, which need no account.
    static func sportsProvider(for type: ProviderChoice) -> SportsProvider {
        if backend(for: type) == .demo {
            // Each type's demo plays an account shaped like the real one:
            // MultiSport's with SMS setup, photo and device binding, Max
            // Fitness's with just a member id and its encrypted code.
            switch type {
            case .multisport:
                return DemoProvider(clock: SystemClock.shared, thisInstallationId: deviceId)
            case .maxfitness:
                return DemoMaxFitnessProvider(clock: SystemClock.shared)
            }
        }
        switch type {
        case .multisport:
            let endpoints = MultisportEndpoints.companion.forCountry(code: region ?? "cz")
            return MultisportProvider(
                endpoints: endpoints,
                api: ApiClient(
                    baseUrl: endpoints.baseUrl,
                    userAgent: endpoints.userAgent,
                    staticHeaders: endpoints.staticHeaders,
                    enableLogging: false,
                    timeoutMillis: 20_000,
                    client: nil
                ),
                clock: SystemClock.shared
            )
        case .maxfitness:
            let endpoints = MaxFitnessEndpoints.companion.CZ
            return MaxFitnessProvider(
                endpoints: endpoints,
                api: ApiClient(
                    baseUrl: endpoints.baseUrl,
                    userAgent: endpoints.userAgent,
                    staticHeaders: endpoints.staticHeaders,
                    enableLogging: false,
                    timeoutMillis: 20_000,
                    client: nil
                ),
                clock: SystemClock.shared
            )
        }
    }

    static func makeClient() -> OpenMultisportClient {
        let backend = backend(for: provider)
        let sportsProvider = sportsProvider(for: provider)
        // In "generate" mode the client is told this device's own id, so the
        // card is active only once setup has claimed it here. In "copy" mode it
        // stays nil and the client impersonates the registered device.
        //
        // Not gated on the provider: the demo backend takes the same id as its
        // own registered install, so generate mode behaves there exactly as it
        // does against MultiSport - which is the point of having a demo.
        let localId: String? = loginDeviceMode == "generate" ? deviceId : nil
        let keychain = KeychainSecureStore()
        // The demo's "server side" lives in the same Keychain, attached here so
        // a demo registration survives a relaunch the way a real one does. The
        // watch kept its own files and remembered; the phone forgot everything.
        DemoBackend.shared.attach(store: keychain)
        // Each provider's account under its own keys, so another service's
        // sign-in can sit beside this one. Opening it moves the single-account
        // layout of 1.2 and 1.3 under the selected provider, once - see
        // `ProviderStorage` - before the client reads anything.
        let store = ProviderStorage.shared.open(store: keychain, providerId: storageId(for: provider, backend: backend))
        return OpenMultisportClient(
            provider: sportsProvider,
            secureStore: store,
            clock: SystemClock.shared,
            localInstallationId: localId,
            deviceInfo: deviceInfo
        )
    }

    /// The person's own cards, in the same Keychain as the session. Not
    /// cached: the store is a thin reader over the Keychain and `CardModel`
    /// keeps the list in memory.
    static func localCards() -> LocalCardStore {
        LocalCardStore(secureStore: KeychainSecureStore())
    }

    /// What the SMS registration calls tell the server about this device.
    ///
    /// The official app sends the real make, model and OS, and the account's
    /// device list is what a member reads to recognise their own phones — so
    /// sending a placeholder would put a stranger in that list.
    static var deviceInfo: DeviceInfo {
        #if os(watchOS)
        let device = WKInterfaceDevice.current()
        return DeviceInfo(
            phoneName: device.name,
            osVersionNumber: device.systemVersion,
            phoneBrand: "Apple",
            phoneModel: hardwareIdentifier
        )
        #else
        let device = UIDevice.current
        return DeviceInfo(
            phoneName: device.name,
            osVersionNumber: device.systemVersion,
            phoneBrand: "Apple",
            phoneModel: hardwareIdentifier
        )
        #endif
    }

    /// e.g. "iPhone15,3". `UIDevice.model` only ever says "iPhone".
    private static var hardwareIdentifier: String {
        var info = utsname()
        uname(&info)
        // Sized before the inout access opens: reading `info.machine` inside
        // the closure would overlap the exclusive access to it.
        let capacity = MemoryLayout.size(ofValue: info.machine)
        let identifier = withUnsafePointer(to: &info.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(validatingUTF8: $0)
            }
        }
        return identifier ?? "Apple"
    }

    /// How login picks this device's id. "generate" (default) mints a fresh id
    /// that must be claimed via card setup; "copy" impersonates the registered
    /// device and shows the QR immediately.
    static var loginDeviceMode: String {
        UserDefaults.standard.string(forKey: "loginDeviceMode") ?? "generate"
    }

    /// A stable per-install identifier, for APIs that bind a token to a device.
    static var deviceId: String {
        // Lowercased to match .NET's canonical GUID form. `Guid.Parse` does not
        // care, but our own comparisons against the server's
        // `currentVAPhoneInstallationId` are string equality - and Swift's
        // `UUID().uuidString` is uppercase, so an id registered by this app
        // could never equal the lowercase one the server echoed back. That
        // reads as "the card is on another device" when it is on this one.
        if let existing = UserDefaults.standard.string(forKey: "deviceId") {
            return existing.lowercased()
        }
        let generated = UUID().uuidString.lowercased()
        UserDefaults.standard.set(generated, forKey: "deviceId")
        return generated
    }

    /// Forgets the local device id, so the next `deviceId` access mints a fresh
    /// one. Called on sign-out so a new login starts from a clean identity.
    static func clearDeviceId() {
        UserDefaults.standard.removeObject(forKey: "deviceId")
    }
}
