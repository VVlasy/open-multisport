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
    /**
     * Where the card is, as a [CardLocation] name, and when the phone decided
     * that. Every payload carries both, so the watch never has to infer custody
     * from what a message happens to contain - and never applies an instruction
     * that is older than one it has already seen. Delivery order is not
     * something either transport guarantees.
     */
    val CUSTODY_KEY: String = "custody"
    val CUSTODY_AT_KEY: String = "custodyAt"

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

    fun custody(payload: Map<String, Any?>): String? = payload[CUSTODY_KEY] as? String

    fun custodyAt(payload: Map<String, Any?>): Long? =
        (payload[CUSTODY_AT_KEY] as? Number)?.toLong()

    fun encodeTransfer(
        snapshot: CardSnapshot,
        credentialsJson: String,
        region: String,
        custodyAtMillis: Long,
    ): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        SNAPSHOT_KEY to SnapshotCodec.encode(snapshot),
        TRANSFER_KEY to CardLocation.WATCH.name,
        CUSTODY_KEY to CardLocation.WATCH.name,
        CUSTODY_AT_KEY to custodyAtMillis,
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
    fun encodeReclaim(custodyAtMillis: Long): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        TRANSFER_KEY to CardLocation.PHONE.name,
        CUSTODY_KEY to CardLocation.PHONE.name,
        CUSTODY_AT_KEY to custodyAtMillis,
    )

    /**
     * Not a custody state: the account itself is gone.
     *
     * A revoke says "the card has been taken off this watch", which is a thing
     * that happened to a card the watch still knows about - so the screen keeps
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

    /** Someone took the card back from this watch deliberately. */
    val REASON_WITHDRAWN: String = "WITHDRAWN"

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
