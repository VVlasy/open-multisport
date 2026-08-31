package app.openmultisport.core.sync

import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.SnapshotCodec

/**
 * The phone-to-watch contract, in one place so both sides agree.
 *
 * The transports differ - WatchConnectivity on Apple, the Wearable Data Layer
 * on Android - but both carry the same thing: one key holding a JSON
 * [CardSnapshot]. Keeping the payload to a single self-describing blob means
 * the watch never has to reason about partial state.
 */
object WatchSync {
    /** WatchConnectivity application-context key / Data Layer item key. */
    val SNAPSHOT_KEY: String = "snapshot"

    /** Data Layer path (Android only; Apple ignores it). */
    val DATA_PATH: String = "/open-multisport/snapshot"

    /** Bumped when the payload shape changes so an old watch build can refuse it. */
    val PROTOCOL_VERSION: Int = 1

    val VERSION_KEY: String = "protocol"

    fun encode(snapshot: CardSnapshot): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        SNAPSHOT_KEY to SnapshotCodec.encode(snapshot),
    )

    /**
     * Reads a payload from the phone. Returns null for anything unusable - a
     * missing key, a newer protocol, or malformed JSON - so the watch falls
     * back to whatever it already had rather than showing nothing.
     */
    fun decode(payload: Map<String, Any?>): CardSnapshot? {
        val version = (payload[VERSION_KEY] as? Number)?.toInt() ?: PROTOCOL_VERSION
        if (version > PROTOCOL_VERSION) return null
        val text = payload[SNAPSHOT_KEY] as? String ?: return null
        return SnapshotCodec.decode(text)
    }
}
