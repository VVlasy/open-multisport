package app.openmultisport.core.sync

import app.openmultisport.core.model.CardLocation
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
    val PROTOCOL_VERSION: Int = 2

    val VERSION_KEY: String = "protocol"

    // ── Card custody keys (v2) ───────────────────────────────────────
    val TRANSFER_KEY: String = "transfer"
    val CREDENTIALS_KEY: String = "credentials"
    val REVOKE_KEY: String = "revoke"

    /**
     * The provider region the phone is signed in to.
     *
     * A transferred watch talks to the API on its own, so it has to know which
     * country's endpoints to use. Without this it would fall back to a hardcoded
     * one and every refresh outside that country would fail.
     */
    val REGION_KEY: String = "region"

    fun encode(snapshot: CardSnapshot): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        SNAPSHOT_KEY to SnapshotCodec.encode(snapshot),
    )

    fun encodeTransfer(
        snapshot: CardSnapshot,
        credentialsJson: String,
        region: String,
    ): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        SNAPSHOT_KEY to SnapshotCodec.encode(snapshot),
        TRANSFER_KEY to CardLocation.WATCH.name,
        CREDENTIALS_KEY to credentialsJson,
        REGION_KEY to region,
    )

    /**
     * The card is coming back to the phone.
     *
     * Deliberately not a revoke. Revoking says "this watch must not show this
     * card again"; reclaiming says "the phone holds it now, so you are a mirror
     * again" - the watch keeps the card and keeps showing it while the phone is
     * nearby. Sending a revoke for a reclaim leaves the watch permanently
     * marked as revoked while the phone carries on syncing to it, which is a
     * contradiction the watch cannot show sensibly.
     */
    fun encodeReclaim(): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        TRANSFER_KEY to CardLocation.PHONE.name,
    )

    fun encodeRevoke(): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        REVOKE_KEY to CardLocation.REVOKED.name,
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

    fun isTransfer(payload: Map<String, Any?>): Boolean =
        payload[TRANSFER_KEY] as? String == CardLocation.WATCH.name

    fun isReclaim(payload: Map<String, Any?>): Boolean =
        payload[TRANSFER_KEY] as? String == CardLocation.PHONE.name

    fun isRevoke(payload: Map<String, Any?>): Boolean =
        payload[REVOKE_KEY] as? String == CardLocation.REVOKED.name

    fun credentials(payload: Map<String, Any?>): String? =
        payload[CREDENTIALS_KEY] as? String

    fun region(payload: Map<String, Any?>): String? =
        payload[REGION_KEY] as? String
}
