package app.openmultisport.core.store

import app.openmultisport.core.FixedClock
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.cards.LocalCard
import app.openmultisport.core.cards.LocalCardStore
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.provider.FakeProvider
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class ProviderStorageTest {

    private val clock = FixedClock(1_700_000_000_000)

    /**
     * A store as the released 1.2 app leaves it: the client signed in and
     * refreshed against the bare store, which is exactly what 1.2 did - its
     * key names are the ones in StoreKeys today. Plus a setup phone and a
     * watch contact, which 1.2 also wrote.
     */
    private suspend fun storeFrom12(): InMemorySecureStore {
        val store = InMemorySecureStore()
        val client = OpenMultisportClient(FakeProvider(), store, clock)
        assertTrue(client.signIn("me@example.test", "secret").isSuccess)
        assertTrue(client.refreshSnapshot().isSuccess)
        store.write(StoreKeys.SETUP_PHONE, "+420777000111")
        store.write(StoreKeys.WATCH_CONTACT, "1699999999000")
        return store
    }

    @Test
    fun aSignedIn12AccountMovesUnderItsProviderAndStaysSignedIn() = runTest {
        val store = storeFrom12()
        val before = ProviderStorage.ACCOUNT_KEYS.associateWith { store.read(it) }
        assertNotNull(before[StoreKeys.SESSION])
        assertNotNull(before[StoreKeys.SNAPSHOT])

        assertEquals(ProviderStorage.Migration.MIGRATED, ProviderStorage.migrate(store, "multisport"))

        for ((key, value) in before) {
            assertNull(store.read(key), "old $key left behind")
            assertEquals(value, store.read("multisport/$key"), "$key not carried over")
        }
        assertEquals(ProviderStorage.LAYOUT_PER_PROVIDER, store.read(ProviderStorage.LAYOUT_KEY))

        // The upgraded app's client, on the scoped store, is the same account.
        val upgraded = OpenMultisportClient(FakeProvider(), ProviderStorage.open(store, "multisport"), clock)
        assertTrue(upgraded.isSignedIn)
        assertNotNull(upgraded.cachedSnapshot())
        assertEquals("+420777000111", upgraded.setupPhoneNumber)
    }

    @Test
    fun runningItAgainChangesNothing() = runTest {
        val store = storeFrom12()
        ProviderStorage.migrate(store, "multisport")
        val after = store.snapshotOfKeys()

        assertEquals(ProviderStorage.Migration.ALREADY_DONE, ProviderStorage.migrate(store, "multisport"))
        assertEquals(after, store.snapshotOfKeys())
    }

    @Test
    fun aFreshInstallIsMarkedAndHasNothingToMove() {
        val store = InMemorySecureStore()
        assertEquals(ProviderStorage.Migration.NOTHING_TO_MOVE, ProviderStorage.migrate(store, "multisport"))
        assertEquals(ProviderStorage.LAYOUT_PER_PROVIDER, store.read(ProviderStorage.LAYOUT_KEY))
    }

    @Test
    fun theOwnCardsOf13StayWhereTheyAre() = runTest {
        val store = storeFrom12()
        val card = LocalCard("c1", "Gym", "123456", Symbology.CODE_128, "", "E4572E", 1L)
        LocalCardStore(store).save(card)

        ProviderStorage.migrate(store, "multisport")

        assertEquals(listOf(card), LocalCardStore(ProviderStorage.open(store, "multisport")).list())
        assertNotNull(store.read(StoreKeys.LOCAL_CARDS))
    }

    @Test
    fun aCopyThatDoesNotReadBackLeavesThe12AccountAsItWas() = runTest {
        val seeded = storeFrom12()
        val before = seeded.snapshotOfKeys()
        val failing = DroppingStore(seeded, dropKey = "multisport/${StoreKeys.SNAPSHOT}")

        assertEquals(ProviderStorage.Migration.FAILED, ProviderStorage.migrate(failing, "multisport"))
        assertEquals(before, seeded.snapshotOfKeys())

        // And the app goes on with the older layout, still signed in.
        val opened = ProviderStorage.open(failing, "multisport")
        assertSame(failing, opened)
        assertTrue(OpenMultisportClient(FakeProvider(), opened, clock).isSignedIn)
    }

    @Test
    fun aRunThatStoppedPartWayIsFinishedFromTheOlderKeys() = runTest {
        val store = storeFrom12()
        // A stale half-copy from an interrupted run, older than what the app
        // went on writing to the older keys.
        store.write("multisport/${StoreKeys.SESSION}", "stale")

        assertEquals(ProviderStorage.Migration.MIGRATED, ProviderStorage.migrate(store, "multisport"))
        val upgraded = OpenMultisportClient(FakeProvider(), ProviderStorage.open(store, "multisport"), clock)
        assertTrue(upgraded.isSignedIn)
    }

    @Test
    fun twoProvidersKeepTheirOwnAccounts() = runTest {
        val store = storeFrom12()
        ProviderStorage.migrate(store, "multisport")

        val demo = OpenMultisportClient(FakeProvider(), ProviderStorage.open(store, "demo"), clock)
        assertTrue(!demo.isSignedIn)
        assertTrue(demo.signIn("demo@example.test", "x").isSuccess)
        demo.signOut()

        val multisport = OpenMultisportClient(FakeProvider(), ProviderStorage.open(store, "multisport"), clock)
        assertTrue(multisport.isSignedIn)
    }

    @Test
    fun theResetListCoversBothLayouts() {
        val keys = ProviderStorage.allKeys(listOf("multisport", "demo"))
        assertTrue(StoreKeys.SESSION in keys)
        assertTrue("multisport/${StoreKeys.SESSION}" in keys)
        assertTrue("demo/${StoreKeys.CREDENTIALS}" in keys)
        assertTrue(StoreKeys.LOCAL_CARDS in keys)
        assertTrue(ProviderStorage.LAYOUT_KEY in keys)
    }

    private fun InMemorySecureStore.snapshotOfKeys(): Map<String, String?> =
        (ProviderStorage.allKeys(listOf("multisport", "demo"))).associateWith { read(it) }

    /** A store that silently loses writes to one key, as a broken keystore might. */
    private class DroppingStore(private val base: SecureStore, private val dropKey: String) : SecureStore {
        override fun read(key: String) = base.read(key)
        override fun write(key: String, value: String) {
            if (key != dropKey) base.write(key, value)
        }
        override fun delete(key: String) = base.delete(key)
    }
}
