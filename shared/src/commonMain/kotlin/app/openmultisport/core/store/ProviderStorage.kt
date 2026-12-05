package app.openmultisport.core.store

/**
 * Account data stored per provider, so several provider accounts can live on
 * one device side by side.
 *
 * Up to 1.3 the app held one account, and its keys - the session, the
 * credentials, the cached card and the rest of [ACCOUNT_KEYS] - were stored
 * under their bare names. From layout 2 each provider's copy sits under
 * `<provider id>/<key>` (the provider id is the card type's id: `multisport`,
 * `demo`), and [ScopedSecureStore] does the prefixing, so the client reads and
 * writes the same [StoreKeys] names as before and never knows the difference.
 *
 * Keys that are not account data stay global: the person's own cards, the
 * developer photo-status override and the demo backend's "server side".
 *
 * [open] is the one door: it migrates an older layout once, then hands back
 * the store the client should use.
 */
object ProviderStorage {

    /** Which layout the store is in. Kept in the store itself, so it travels with the data it describes. */
    const val LAYOUT_KEY = "storage_layout"

    /** Account keys under `<provider id>/`. */
    const val LAYOUT_PER_PROVIDER = "2"

    /** Everything a provider sign-in owns. */
    val ACCOUNT_KEYS: List<String> = listOf(
        StoreKeys.SESSION,
        StoreKeys.SNAPSHOT,
        StoreKeys.CREDENTIALS,
        StoreKeys.TRANSFER_STATE,
        StoreKeys.DEVICE_BINDING,
        StoreKeys.SETUP_PHONE,
        StoreKeys.WATCH_CONTACT,
    )

    /** The keys that are not any one provider's. */
    val GLOBAL_KEYS: List<String> = listOf(
        StoreKeys.LOCAL_CARDS,
        StoreKeys.DEMO_BACKEND,
        StoreKeys.PHOTO_STATUS_OVERRIDE,
    )

    fun scopedKey(providerId: String, key: String): String = "$providerId/$key"

    enum class Migration {
        /** Already in the per-provider layout. */
        ALREADY_DONE,

        /** Nothing to move: a fresh install. Now marked as the new layout. */
        NOTHING_TO_MOVE,

        /** The older layout's account data moved under the provider. */
        MIGRATED,

        /**
         * A copy did not read back as written. The older keys are untouched and
         * nothing is marked, so the next launch tries again; until then the
         * client keeps using the older layout, signed in as before.
         */
        FAILED,
    }

    /**
     * Moves the single-account layout of 1.2 and 1.3 under [providerId], once.
     *
     * Every value is written to its new key and read back before any old key
     * is deleted, and the layout is marked only when all of it has moved - so
     * a crash or a failing store at any point leaves the account readable, and
     * running it again is safe. Until the layout is marked the older keys are
     * the truth (the app has kept using them), so a copy left by a run that
     * stopped part-way is simply overwritten; a copy that does not read back
     * is removed again.
     *
     * @param providerId the provider the older layout's account belonged to:
     *   the one the app had selected, which for 1.2 is MultiSport unless a
     *   developer switched to the demo.
     */
    fun migrate(store: SecureStore, providerId: String): Migration {
        if (store.read(LAYOUT_KEY) == LAYOUT_PER_PROVIDER) return Migration.ALREADY_DONE

        val legacy = ACCOUNT_KEYS.mapNotNull { key -> store.read(key)?.let { key to it } }
        if (legacy.isEmpty()) {
            store.write(LAYOUT_KEY, LAYOUT_PER_PROVIDER)
            return Migration.NOTHING_TO_MOVE
        }

        val written = mutableListOf<String>()
        fun undo(): Migration {
            written.forEach(store::delete)
            return Migration.FAILED
        }
        for ((key, value) in legacy) {
            val target = scopedKey(providerId, key)
            store.write(target, value)
            written += target
            if (store.read(target) != value) return undo()
        }
        store.write(LAYOUT_KEY, LAYOUT_PER_PROVIDER)
        if (store.read(LAYOUT_KEY) != LAYOUT_PER_PROVIDER) {
            store.delete(LAYOUT_KEY)
            return undo()
        }
        for ((key, _) in legacy) store.delete(key)
        return Migration.MIGRATED
    }

    /**
     * The store a client for [providerId] should use: migrated first, then
     * scoped to the provider. If the migration could not finish, the store
     * as it is, so the account in the older layout stays signed in.
     */
    fun open(store: SecureStore, providerId: String): SecureStore =
        when (migrate(store, providerId)) {
            Migration.FAILED -> store
            else -> ScopedSecureStore(store, providerId)
        }

    /**
     * Every key a reinstall or factory reset has to clear: both layouts'
     * account keys for each provider, the global ones and the layout marker.
     */
    fun allKeys(providerIds: List<String>): List<String> =
        ACCOUNT_KEYS +
            providerIds.flatMap { id -> ACCOUNT_KEYS.map { scopedKey(id, it) } } +
            GLOBAL_KEYS +
            LAYOUT_KEY
}

/**
 * One provider's view of the store: its account keys under `<provider id>/`,
 * everything else passed through as it is.
 */
class ScopedSecureStore(
    private val base: SecureStore,
    val providerId: String,
) : SecureStore {
    private fun map(key: String): String =
        if (key in ProviderStorage.ACCOUNT_KEYS) ProviderStorage.scopedKey(providerId, key) else key

    override fun read(key: String): String? = base.read(map(key))
    override fun write(key: String, value: String) = base.write(map(key), value)
    override fun delete(key: String) = base.delete(map(key))
}
