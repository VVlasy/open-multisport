package app.openmultisport.core.cards

import app.openmultisport.core.store.SecureStore
import app.openmultisport.core.store.StoreKeys
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

/**
 * The person's own cards, kept as one JSON list in the secure store.
 *
 * A list rather than a key per card because the whole of it is read on every
 * screen that shows cards and written only when someone adds, edits or
 * removes one - a few times in the life of an install. Order is the order of
 * adding, which is what people expect of a wallet.
 *
 * Not touched by sign-out: these cards belong to no account. Cleared only by
 * the factory reset, which names the key.
 */
class LocalCardStore(private val secureStore: SecureStore) {

    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val serializer = ListSerializer(LocalCard.serializer())

    fun list(): List<LocalCard> =
        secureStore.read(StoreKeys.LOCAL_CARDS)?.let { stored ->
            runCatching { json.decodeFromString(serializer, stored) }.getOrNull()
        } ?: emptyList()

    fun get(id: String): LocalCard? = list().firstOrNull { it.id == id }

    /** Adds the card, or replaces the one with the same id in place. */
    fun save(card: LocalCard) {
        val current = list()
        val index = current.indexOfFirst { it.id == card.id }
        val updated = if (index >= 0) current.toMutableList().also { it[index] = card } else current + card
        write(updated)
    }

    fun delete(id: String) {
        val current = list()
        val remaining = current.filterNot { it.id == id }
        if (remaining.size != current.size) write(remaining)
    }

    val isEmpty: Boolean get() = list().isEmpty()

    private fun write(cards: List<LocalCard>) {
        if (cards.isEmpty()) secureStore.delete(StoreKeys.LOCAL_CARDS)
        else secureStore.write(StoreKeys.LOCAL_CARDS, json.encodeToString(serializer, cards))
    }
}
