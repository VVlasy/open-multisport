import Foundation
import Shared

/// Undoes the one thing iOS deliberately does not clean up when an app is
/// deleted: the Keychain.
///
/// Deleting an app removes its container - UserDefaults, Documents, Application
/// Support - but Keychain items belong to the bundle id and survive. Reinstall,
/// and the app silently reads back the session, the credentials, the custody
/// state and the device binding from before.
///
/// For a login that is merely surprising. For the rest it is wrong: a fresh
/// install can otherwise believe its card is on an Apple Watch that no longer
/// has the app, or that this device was superseded by one the user has since
/// stopped using, with no way to reach either screen to fix it.
///
/// UserDefaults *is* wiped with the container, so a missing marker is exactly
/// "this bundle id has Keychain items but has never run since being installed".
enum FreshInstall {

    private static let markerKey = "installMarker.v1"

    /// Must run before anything reads the store - i.e. before the shared client
    /// is built - or the values are already in memory by the time they go.
    static func purgeKeychainIfReinstalled() {
        guard !UserDefaults.standard.bool(forKey: markerKey) else { return }

        let store = KeychainSecureStore()
        let keys = [
            StoreKeys.shared.SESSION,
            StoreKeys.shared.SNAPSHOT,
            StoreKeys.shared.CREDENTIALS,
            StoreKeys.shared.TRANSFER_STATE,
            StoreKeys.shared.DEVICE_BINDING,
        ]
        for key in keys {
            store.delete(key: key)
        }

        UserDefaults.standard.set(true, forKey: markerKey)
        print("[install] first launch for this container; cleared leftover Keychain state")
    }
}
