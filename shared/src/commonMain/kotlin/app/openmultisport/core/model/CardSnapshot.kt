package app.openmultisport.core.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

const val SNAPSHOT_VERSION: Int = 1

/**
 * Everything the card screen needs, in one serializable value.
 *
 * The same type is the on-device cache, the state the phone UI renders, and the
 * payload handed to the watch. Keeping it to one type is what makes the watch
 * able to render with no network: whatever the phone last knew, the watch has.
 */
@Serializable
data class CardSnapshot(
    val version: Int = SNAPSHOT_VERSION,
    val generatedAtMillis: Long,
    val member: Member? = null,
    val card: Card,
    val credential: CheckInCredential,
    val usage: UsageSummary? = null,
    val recentVisits: List<Visit> = emptyList(),
    val photoVerificationStatus: PhotoVerificationStatus? = null,
) {
    fun ageMillis(nowMillis: Long): Long = (nowMillis - generatedAtMillis).coerceAtLeast(0)
}

/**
 * JSON codec for the snapshot.
 *
 * Exposed as an object rather than as extension functions so that Swift and
 * Kotlin/JVM callers get the same flat API: `SnapshotCodec.shared.encode(...)`.
 */
object SnapshotCodec {
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    fun encode(snapshot: CardSnapshot): String = json.encodeToString(CardSnapshot.serializer(), snapshot)

    /** Returns null rather than throwing - callers are UI code on two platforms. */
    fun decode(text: String): CardSnapshot? = runCatching {
        json.decodeFromString(CardSnapshot.serializer(), text)
    }.getOrNull()
}
