package app.openmultisport.core.store

/**
 * Key/value storage for the token and the cached snapshot.
 *
 * An interface rather than expect/actual on purpose: on Apple the Keychain
 * implementation lives in Swift (see `KeychainSecureStore.swift`) and is passed
 * in, which keeps Keychain handling in the language with the best API for it
 * and keeps this module free of C interop.
 */
interface SecureStore {
    fun read(key: String): String?
    fun write(key: String, value: String)
    fun delete(key: String)
}

/** For tests, previews and the demo provider. */
class InMemorySecureStore(initial: Map<String, String> = emptyMap()) : SecureStore {
    private val values = initial.toMutableMap()

    override fun read(key: String): String? = values[key]
    override fun write(key: String, value: String) {
        values[key] = value
    }

    override fun delete(key: String) {
        values.remove(key)
    }
}

object StoreKeys {
    const val SESSION = "session.v1"

    /**
     * The demo backend's whole "server side", so a demo registration survives
     * the app being killed the way a real one does. Deliberately NOT wiped on
     * sign-out - the server does not forget you when you sign out - only by
     * the demo's own reset controls and the factory reset.
     */
    const val DEMO_BACKEND = "demo_backend.v1"
    const val SNAPSHOT = "snapshot.v1"

    /**
     * The sign-in credentials, kept so an expired session can be renewed.
     *
     * Only written for providers that issue no refresh token - MultiSport's
     * password grant is one, and the official app does exactly the same thing.
     * Storage is the platform keystore (iOS Keychain / Android Keystore), the
     * same place the access token lives, and it is deleted on sign-out.
     */
    const val CREDENTIALS = "credentials.v1"
    const val TRANSFER_STATE = "transfer.v1"

    /** The virtual-access device this install claims. See `DeviceBinding`. */
    const val DEVICE_BINDING = "device_binding.v1"

    /**
     * The installation id this phone minted, and whether it is here or on
     * the watch. See `DeviceIdentity`. In the keystore, where the official
     * app's `AppInstallationId` is not: the id is the whole credential.
     * Goes with the session on sign-out.
     */
    const val DEVICE_IDENTITY = "device_identity.v1"

    /**
     * The developer override of the photo verification status, by enum name.
     * A setting, not account data: it survives sign-out like the login mode
     * does, and only the factory reset clears it.
     */
    const val PHOTO_STATUS_OVERRIDE = "photo_status_override.v1"

    /**
     * The phone number card setup was confirmed with.
     *
     * Kept because it is the one thing about the registration a member can
     * check against their own knowledge - a device id proves nothing to anybody
     * - and because a card set up with the wrong number is a plausible mistake
     * that is otherwise invisible. Goes with the session on sign-out.
     */
    const val SETUP_PHONE = "setup_phone.v1"

    /**
     * When the watch last spoke to this phone, as epoch millis.
     *
     * Its own key on purpose. It used to live inside [TRANSFER_STATE], and
     * recording a contact meant read-copy-write of the whole custody record -
     * so a contact handled around the moment of a transfer could read the
     * pre-transfer state and write it back, quietly undoing the hand-off. A
     * stamp that owns its key can never touch custody.
     */
    const val WATCH_CONTACT = "watch_contact.v1"
}
