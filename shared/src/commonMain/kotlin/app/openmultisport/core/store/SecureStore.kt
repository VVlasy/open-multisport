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
}
