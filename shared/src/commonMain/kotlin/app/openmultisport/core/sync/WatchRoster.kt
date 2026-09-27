package app.openmultisport.core.sync

import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

/** A watch this phone has heard from, as the transfer wizard lists it. */
@Serializable
data class KnownWatch(
    /** The watch app's own install id - what a transfer is pinned to. */
    val id: String,
    /** What the wearer calls it, when the watch said. Older builds do not. */
    val name: String? = null,
    val lastSeenMillis: Long,
)

/**
 * The watches this phone knows about, for choosing which one gets the card.
 *
 * Needed on Apple because WatchConnectivity cannot list paired watches: it
 * talks to whichever one is active and says nothing about the rest. So the
 * phone writes down each watch that speaks to it, and the transfer wizard
 * offers a choice only once it has heard from more than one. Android lists
 * its watches live from the Data Layer and does not keep one of these.
 *
 * A watch that was unpaired never says so, so an entry is dropped after
 * [FORGET_AFTER_MILLIS] of silence. A watch still in use speaks every time
 * its app opens and comes straight back.
 */
object WatchRoster {

    const val FORGET_AFTER_MILLIS: Long = 30L * 24 * 60 * 60 * 1000

    private val json = Json { ignoreUnknownKeys = true }
    private val serializer = ListSerializer(KnownWatch.serializer())

    fun encode(watches: List<KnownWatch>): String = json.encodeToString(serializer, watches)

    /** Unreadable or absent storage is an empty roster, not an error. */
    fun decode(text: String?): List<KnownWatch> {
        if (text.isNullOrEmpty()) return emptyList()
        return runCatching { json.decodeFromString(serializer, text) }.getOrDefault(emptyList())
    }

    /**
     * Notes that [id] just spoke. A null or blank [name] keeps the one already
     * known: a request from an older watch build must not erase it.
     */
    fun record(watches: List<KnownWatch>, id: String, name: String?, nowMillis: Long): List<KnownWatch> {
        val cleanName = name?.trim()?.takeIf { it.isNotEmpty() }
        val existing = watches.firstOrNull { it.id.equals(id, ignoreCase = true) }
        val updated = KnownWatch(
            id = existing?.id ?: id,
            name = cleanName ?: existing?.name,
            lastSeenMillis = maxOf(nowMillis, existing?.lastSeenMillis ?: 0L),
        )
        return listOf(updated) + watches.filterNot { it.id.equals(id, ignoreCase = true) }
    }

    /** The watches still worth offering, most recently heard from first. */
    fun current(watches: List<KnownWatch>, nowMillis: Long): List<KnownWatch> =
        watches
            .filter { nowMillis - it.lastSeenMillis <= FORGET_AFTER_MILLIS }
            .sortedByDescending { it.lastSeenMillis }
}
