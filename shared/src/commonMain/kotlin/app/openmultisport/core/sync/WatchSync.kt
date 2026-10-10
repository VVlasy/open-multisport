package app.openmultisport.core.sync

import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.DeviceFingerprint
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

    /**
     * Bumped when the payload shape changes so an old watch build can refuse it.
     *
     * v3: the installation id moves with the card. A transfer still carries
     * it inside the snapshot; after that the phone sends only the id's
     * fingerprint ([FINGERPRINT_KEY]) in attestations, and the id crosses the
     * link once more only when the watch returns it ([RETURNED_ID_KEY]).
     */
    val PROTOCOL_VERSION: Int = 3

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

    // ── The id and its fingerprint (v3) ──────────────────────────────
    /**
     * SHA-256 of the installation id the server currently reports, as the
     * phone last saw it. Rides with every attestation and every revoke, so a
     * watch that cannot reach the API itself - a Garmin has no internet of
     * its own - can still ask whether the registration has drifted: it hashes
     * the id it holds and compares. The id itself never travels this way.
     */
    val FINGERPRINT_KEY: String = "fingerprint"

    /**
     * When the phone last confirmed the registration with the server, as
     * epoch millis - the generation time of the snapshot the fingerprint
     * came from. A watch holding the card renews its lease from this stamp,
     * never from the moment the payload happened to arrive.
     */
    val VERIFIED_AT_KEY: String = "verifiedAt"

    /**
     * Phone → watch, while the card is on the watch: "the registration is
     * still yours, as of [VERIFIED_AT_KEY]". Not a custody instruction - it
     * carries the stored custody stamp, not a fresh one, and the watch must
     * not treat it as news about custody - so it has a marker of its own.
     */
    val ATTEST_KEY: String = "attest"

    /**
     * Watch → phone, answering a reclaim: the installation id, coming home.
     * The only payload after a transfer that carries the id in clear. The
     * phone accepts it only when its hash is the fingerprint the phone kept.
     */
    val RETURNED_ID_KEY: String = "returnedInstallationId"

    fun encode(snapshot: CardSnapshot): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        SNAPSHOT_KEY to SnapshotCodec.encode(snapshot),
    )

    /**
     * The phone vouching for the watch's registration without handing over
     * anything a code could be made from.
     *
     * @param fingerprint SHA-256 of the id the server reports, from the
     * phone's latest refresh.
     * @param verifiedAtMillis when that refresh happened.
     * @param custodyAtMillis the phone's *stored* custody stamp, so the
     * watch's stamp guard sees nothing newer and changes nothing.
     */
    fun encodeAttest(fingerprint: String, verifiedAtMillis: Long, custodyAtMillis: Long): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        ATTEST_KEY to CardLocation.WATCH.name,
        CUSTODY_KEY to CardLocation.WATCH.name,
        CUSTODY_AT_KEY to custodyAtMillis,
        FINGERPRINT_KEY to fingerprint,
        VERIFIED_AT_KEY to verifiedAtMillis,
    )

    fun isAttest(payload: Map<String, Any?>): Boolean =
        payload[ATTEST_KEY] as? String == CardLocation.WATCH.name

    fun fingerprint(payload: Map<String, Any?>): String? = payload[FINGERPRINT_KEY] as? String

    fun verifiedAt(payload: Map<String, Any?>): Long? = (payload[VERIFIED_AT_KEY] as? Number)?.toLong()

    /**
     * What a payload's fingerprint says about the id a watch holds: true when
     * the server still points at it, false when the registration has moved,
     * null when the payload carries no fingerprint and says nothing either way.
     */
    fun verifies(payload: Map<String, Any?>, heldInstallationId: String?): Boolean? {
        val fingerprint = fingerprint(payload) ?: return null
        return DeviceFingerprint.matches(fingerprint, heldInstallationId)
    }

    /** The watch handing the id back. Sent with the reclaim acknowledgement. */
    fun encodeReturn(installationId: String, custodyAtMillis: Long): Map<String, Any> = mapOf(
        VERSION_KEY to PROTOCOL_VERSION,
        CUSTODY_KEY to CardLocation.PHONE.name,
        CUSTODY_AT_KEY to custodyAtMillis,
        RETURNED_ID_KEY to installationId,
    )

    fun returnedInstallationId(payload: Map<String, Any?>): String? =
        (payload[RETURNED_ID_KEY] as? String)?.takeIf { it.isNotBlank() }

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

    /**
     * @param fingerprint SHA-256 of the id the server reports now, when the
     * phone knows it. A watch cut off because the card moved can then show
     * that the id it holds is no longer the registered one rather than take
     * the phone's word for it.
     */
    fun encodeRevoke(custodyAtMillis: Long, reason: String, fingerprint: String? = null): Map<String, Any> = buildMap {
        put(VERSION_KEY, PROTOCOL_VERSION)
        put(REVOKE_KEY, CardLocation.REVOKED.name)
        put(CUSTODY_KEY, CardLocation.REVOKED.name)
        put(CUSTODY_AT_KEY, custodyAtMillis)
        put(REASON_KEY, reason)
        if (fingerprint != null) put(FINGERPRINT_KEY, fingerprint)
    }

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

/**
 * How long a watch may keep showing the code without anyone confirming that
 * the registration is still its own.
 *
 * A watch holding the id can mint codes for ever, and nothing on the server
 * stops it - which is fine while the registration is really still the pair's,
 * and wrong the day the member activates the card on a new phone. The watch
 * learns that from the server (if it has internet), or from the phone's
 * attestation (if it is near), and either renews the lease. Forty-eight hours
 * with neither and the watch withholds the code until one of them turns up.
 * The same forty-eight hours after which the phone may revoke a silent watch:
 * by the time the phone is allowed to give up on the watch, the watch has
 * already given up on itself.
 */
object WatchLease {
    const val LEASE_MILLIS: Long = 48L * 3_600_000

    /** Valid from a verification until [LEASE_MILLIS] later. A clock set back never expires it early. */
    fun isValid(lastVerifiedMillis: Long?, nowMillis: Long): Boolean {
        if (lastVerifiedMillis == null) return false
        return nowMillis - lastVerifiedMillis < LEASE_MILLIS
    }

    fun expiresAtMillis(lastVerifiedMillis: Long): Long = lastVerifiedMillis + LEASE_MILLIS

    fun remainingMillis(lastVerifiedMillis: Long?, nowMillis: Long): Long {
        if (lastVerifiedMillis == null) return 0L
        return (expiresAtMillis(lastVerifiedMillis) - nowMillis).coerceAtLeast(0L)
    }
}
