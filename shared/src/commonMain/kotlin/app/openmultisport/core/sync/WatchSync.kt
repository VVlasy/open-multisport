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

    // ── Custody keys (v2) ────────────────────────────────────────────
    /**
     * What the phone says about the card, as a [CardLocation] name or
     * [SIGNED_OUT], and when it decided that. Every payload carries both, so
     * the watch never infers state from what a message happens to contain,
     * and never applies an instruction older than one it has already seen.
     * Delivery order is not something either transport guarantees.
     *
     * The card never leaves the phone: PHONE means "show it, you are a
     * mirror", REVOKED means "the card went to another device or is not set
     * up, show nothing". 1.2 phones could also send WATCH with the member's
     * credentials to hand the card to one watch; a 1.3 watch treats that as
     * PHONE and drops the credentials.
     */
    val CUSTODY_KEY: String = "custody"
    val CUSTODY_AT_KEY: String = "custodyAt"

    val REVOKE_KEY: String = "revoke"

    fun encode(snapshot: CardSnapshot): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        SNAPSHOT_KEY to SnapshotCodec.encode(snapshot),
    )

    fun custody(payload: Map<String, Any?>): String? = payload[CUSTODY_KEY] as? String

    fun custodyAt(payload: Map<String, Any?>): Long? =
        (payload[CUSTODY_AT_KEY] as? Number)?.toLong()

    /**
     * Not a custody state: the account itself is gone.
     *
     * A revoke says "the card is not usable here", which is a thing that
     * happened to a card the watch still knows about - so the screen keeps
     * the face and the number in order to explain itself. Signing out is not
     * that: there is no account, so there is nothing true left to show, and a
     * watch that went on displaying the old holder would be lying about who is
     * signed in on the phone.
     */
    val SIGNED_OUT: String = "SIGNED_OUT"

    fun encodeSignOut(custodyAtMillis: Long): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        CUSTODY_KEY to SIGNED_OUT,
        CUSTODY_AT_KEY to custodyAtMillis,
    )

    /** Why a revoke was sent, so the watch can say the same thing the phone does. */
    val REASON_KEY: String = "reason"

    /** The account activated the card on some other device; both are the old one. */
    val REASON_CARD_ELSEWHERE: String = "CARD_ELSEWHERE"

    /** The account has no virtual card registered anywhere yet. */
    val REASON_NOT_SET_UP: String = "NOT_SET_UP"

    fun reason(payload: Map<String, Any?>): String? = payload[REASON_KEY] as? String

    fun encodeRevoke(custodyAtMillis: Long, reason: String): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        REVOKE_KEY to CardLocation.REVOKED.name,
        CUSTODY_KEY to CardLocation.REVOKED.name,
        CUSTODY_AT_KEY to custodyAtMillis,
        REASON_KEY to reason,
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

    fun isRevoke(payload: Map<String, Any?>): Boolean =
        payload[REVOKE_KEY] as? String == CardLocation.REVOKED.name
}
