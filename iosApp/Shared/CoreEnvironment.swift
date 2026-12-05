import Foundation
import Shared
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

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
            // The real backend by default: demo was the right default while
            // the API was unmapped, and is a developer tool now that it is.
            guard let raw = UserDefaults.standard.string(forKey: "provider"),
                  let choice = ProviderChoice(rawValue: raw) else { return .multisport }
            return choice
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "provider") }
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

    static var hasSelectedRegion: Bool { region != nil }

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

    static func makeClient() -> OpenMultisportClient {
        let sportsProvider: SportsProvider
        switch provider {
        case .demo:
            // Read on every use: the demo plays the server, and the server
            // does not know whether this phone has handed its id to a watch.
            sportsProvider = DemoProvider(clock: SystemClock.shared, installationId: { cachedClient?.installationId })
        case .multisport:
            let endpoints = MultisportEndpoints.companion.forCountry(code: region ?? "cz")
            sportsProvider = MultisportProvider(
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
        // In "generate" mode the client mints and keeps this device's own id,
        // and the card is active only once setup has claimed it here. In
        // "copy" mode it mints nothing and impersonates the registered device.
        //
        // Not gated on the provider: the demo backend takes the same id as its
        // own registered install, so generate mode behaves there exactly as it
        // does against MultiSport - which is the point of having a demo.
        // Kotlin/Native exports the COPY entry as `theCopy`: `copy` would
        // collide with NSObject's class method of that name.
        let mode: DeviceIdentityMode = loginDeviceMode == "generate" ? .generate : .theCopy
        let store = KeychainSecureStore()
        // The demo's "server side" lives in the same Keychain, attached here so
        // a demo registration survives a relaunch the way a real one does. The
        // watch kept its own files and remembered; the phone forgot everything.
        DemoBackend.shared.attach(store: store)
        let client = OpenMultisportClient(
            provider: sportsProvider,
            secureStore: store,
            clock: SystemClock.shared,
            identityMode: mode,
            deviceInfo: deviceInfo
        )
        migrateLegacyDeviceId(into: client)
        return client
    }

    /// The installation id this iPhone holds, if any - the core's, read
    /// through the client. Nil in copy mode, and nil while the watch holds
    /// the card: the id goes with the card, and the phone keeps only its
    /// fingerprint. See `DeviceIdentity` in the shared core.
    static var installationId: String? { client.installationId }

    /// Older builds minted the id here, in UserDefaults. The core owns it now
    /// and keeps it in the Keychain, so an id found in defaults is adopted
    /// once and the default removed - a member mid-registration keeps the id
    /// the server knows.
    private static func migrateLegacyDeviceId(into client: OpenMultisportClient) {
        guard let legacy = UserDefaults.standard.string(forKey: "deviceId") else { return }
        if !legacy.isEmpty {
            client.adoptInstallationId(installationId: legacy)
        }
        UserDefaults.standard.removeObject(forKey: "deviceId")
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

}
