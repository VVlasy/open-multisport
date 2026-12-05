package app.openmultisport.core.cards

import app.openmultisport.core.model.Symbology
import app.openmultisport.core.store.InMemorySecureStore
import app.openmultisport.core.store.StoreKeys
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class LocalCardStoreTest {

    private fun card(id: String, name: String = "Gym", payload: String = "12345") =
        LocalCards.prepare(name = name, payload = payload, symbology = Symbology.QR, id = id, nowMillis = 1_000L).getOrThrow()

    @Test
    fun `an empty store lists nothing and holds no key`() {
        val secure = InMemorySecureStore()
        val store = LocalCardStore(secure)
        assertTrue(store.list().isEmpty())
        assertTrue(store.isEmpty)
        assertNull(secure.read(StoreKeys.LOCAL_CARDS))
    }

    @Test
    fun `cards keep the order they were added in and survive a re-read`() {
        val secure = InMemorySecureStore()
        LocalCardStore(secure).apply {
            save(card("a", name = "First"))
            save(card("b", name = "Second"))
        }
        val reread = LocalCardStore(secure).list()
        assertEquals(listOf("First", "Second"), reread.map { it.name })
    }

    @Test
    fun `saving an existing id replaces it in place`() {
        val store = LocalCardStore(InMemorySecureStore())
        store.save(card("a", name = "First"))
        store.save(card("b", name = "Second"))
        store.save(card("a", name = "Renamed"))
        assertEquals(listOf("Renamed", "Second"), store.list().map { it.name })
    }

    @Test
    fun `deleting the last card removes the key`() {
        val secure = InMemorySecureStore()
        val store = LocalCardStore(secure)
        store.save(card("a"))
        store.delete("a")
        assertNull(secure.read(StoreKeys.LOCAL_CARDS))
        assertFalse(store.list().any { it.id == "a" })
    }

    @Test
    fun `garbage in the store reads as no cards rather than a crash`() {
        val secure = InMemorySecureStore(mapOf(StoreKeys.LOCAL_CARDS to "{not json"))
        assertTrue(LocalCardStore(secure).list().isEmpty())
    }

    @Test
    fun `a rendered local card is fixed and never stale`() {
        val rendered = card("a", payload = "ABC-1").render()
        assertEquals("ABC-1", rendered.payload)
        assertEquals(Symbology.QR, rendered.symbology)
        assertNull(rendered.secondsRemaining)
        assertFalse(rendered.isStale)
    }
}
