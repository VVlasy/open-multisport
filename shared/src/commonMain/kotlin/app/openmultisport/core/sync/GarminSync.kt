package app.openmultisport.core.sync

import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceFingerprint
import app.openmultisport.core.model.WatchVerificationRequest
import app.openmultisport.core.model.WatchSignInRequest

/**
 * Which kind of watch is holding, or being offered, the card.
 *
 * One phone can have more than one kind paired - an iPhone with an Apple
 * Watch and a Garmin, an Android phone with a Wear OS watch and a Garmin -
 * and the transfer sheet asks which one when it can see both. The kind is
 * recorded with custody so the phone knows which link to speak over.
 */
enum class WatchKind {
    /** Apple Watch, over WatchConnectivity. */
    APPLE,

    /** Wear OS, over the Wearable Data Layer. */
    WEAR,

    /** Garmin, over Garmin Connect Mobile and the Connect IQ SDK. */
    GARMIN,
}

/**
 * The phone-to-Garmin contract, in one place so both phone apps build the
 * same messages and the watch reads one shape.
 *
 * Connect IQ carries dictionaries of numbers, strings, booleans and nested
 * dictionaries, and nothing bigger than a few kilobytes comfortably - so the
 * watch gets a compact card, not the snapshot JSON the other watches get.
 * Every stamp is a decimal string of epoch millis: the Connect IQ bridge's
 * handling of 64-bit numbers differs between the two phone SDKs, and a
 * custody stamp that arrived truncated would be a custody stamp from 1970.
 *
 * The keys mirror [WatchSync] where the idea is the same (`custody`,
 * `custodyAt`, `attest`, `fingerprint`, `verifiedAt`, `returnedInstallationId`)
 * so the three watch receivers read as one design.
 */
object GarminSync {

    /**
     * The watch app's Connect IQ id, from `garminApp/manifest.xml`. The phone
     * addresses the watch app by it; the two must never drift apart.
     */
    const val APP_ID: String = "4f0e4b7a2d1c4e0f9b7a6c5d3e2f1a0b"

    val PROTOCOL_VERSION: Int = WatchSync.PROTOCOL_VERSION

    const val PROTOCOL_KEY: String = "protocol"
    const val CUSTODY_KEY: String = "custody"
    const val CUSTODY_AT_KEY: String = "custodyAt"
    const val TRANSFER_KEY: String = "transfer"
    const val CREDENTIAL_KEY: String = "credential"
    const val CARD_KEY: String = "card"
    const val REASON_KEY: String = "reason"
    const val ATTEST_KEY: String = "attest"
    const val FINGERPRINT_KEY: String = "fingerprint"
    const val VERIFIED_AT_KEY: String = "verifiedAt"
    const val LANGUAGE_KEY: String = "lang"

    /**
     * The verification request the watch can make itself ([encodeVerification]),
     * with a transfer, a sync and an attestation: the token in it is the
     * session's at the time, and every refresh carries the current one.
     */
    const val VERIFY_KEY: String = "verify"

    /** The sign-in the watch may make itself, with every message that carries [VERIFY_KEY] - see [WatchSignInRequest]. */
    const val LOGIN_KEY: String = "login"

    /**
     * True on a plain sync when the phone holds the installation id again:
     * the watch's cue to drop the copy it kept for the reclaim answer. The id
     * itself is not sent - a Garmin that is not holding the card has no use
     * for it, and the point of the design is that it crosses the link once
     * each way.
     */
    const val HAS_INSTALLATION_ID_KEY: String = "hasInstallationId"

    // ── Watch → phone ──────────────────────────────────────────────
    const val REQUEST_KEY: String = "request"
    const val DEVICE_KEY: String = "device"
    val RETURNED_ID_KEY: String = WatchSync.RETURNED_ID_KEY
    const val CUSTODY_CHANGED_KEY: String = "custodyChanged"
    /** The HTTP status the watch's own verification last got, 0 for none; 401 asks for a fresh request. */
    const val VERIFY_STATUS_KEY: String = "verifyStatus"

    const val REQUEST_CHECKIN: String = "checkin"
    const val REQUEST_ACK: String = "ack"
    const val REQUEST_SNAPSHOT: String = "snapshot"

    /** The card's public fields, as the watch draws them. No id in here. */
    fun card(snapshot: CardSnapshot): Map<String, Any> {
        val credential = snapshot.credential
        val out = mutableMapOf<String, Any>(
            "number" to (snapshot.card.displayNumber ?: ""),
            "plan" to (snapshot.card.planName ?: ""),
            "holder" to (snapshot.card.holderName ?: snapshot.member?.displayName ?: ""),
            "active" to (snapshot.card.status == CardStatus.ACTIVE),
        )
        when (credential) {
            is CheckInCredential.Multisport -> {
                out["cardServiceId"] = credential.cardServiceId
                out["countryCode"] = credential.countryCode
                out["countryWindId"] = credential.countryWindId
            }
            is CheckInCredential.MultisportFingerprint -> {
                out["cardServiceId"] = credential.cardServiceId
                out["countryCode"] = credential.countryCode
                out["countryWindId"] = credential.countryWindId
            }
            else -> Unit
        }
        return out
    }

    /**
     * The hand-off. The only message that carries the installation id, and
     * it carries it exactly once. Null when the snapshot's credential is not
     * a MultiSport one with its id in clear - there is nothing to hand over.
     */
    fun encodeTransfer(
        snapshot: CardSnapshot,
        custodyAtMillis: Long,
        language: String,
    ): Map<String, Any>? {
        val credential = snapshot.credential as? CheckInCredential.Multisport ?: return null
        return mapOf(
            PROTOCOL_KEY to PROTOCOL_VERSION,
            CUSTODY_KEY to CardLocation.WATCH.name,
            CUSTODY_AT_KEY to custodyAtMillis.toString(),
            TRANSFER_KEY to CardLocation.WATCH.name,
            CREDENTIAL_KEY to mapOf(
                "cardServiceId" to credential.cardServiceId,
                "installationId" to DeviceFingerprint.canonical(credential.installationId),
                "countryCode" to credential.countryCode,
                "countryWindId" to credential.countryWindId,
            ),
            CARD_KEY to card(snapshot),
            // The hand-off is the first verification; the lease runs from
            // the refresh the card came from.
            VERIFIED_AT_KEY to snapshot.generatedAtMillis.toString(),
            FINGERPRINT_KEY to credential.fingerprint,
            LANGUAGE_KEY to language,
        )
    }

    /** The reclaim, and the plain sync that follows it. */
    fun encodeSync(
        snapshot: CardSnapshot?,
        custodyAtMillis: Long,
        language: String,
        phoneHoldsInstallationId: Boolean,
    ): Map<String, Any> = buildMap {
        put(PROTOCOL_KEY, PROTOCOL_VERSION)
        put(CUSTODY_KEY, CardLocation.PHONE.name)
        put(CUSTODY_AT_KEY, custodyAtMillis.toString())
        if (snapshot != null) put(CARD_KEY, card(snapshot))
        put(HAS_INSTALLATION_ID_KEY, phoneHoldsInstallationId)
        put(LANGUAGE_KEY, language)
    }

    fun encodeRevoke(custodyAtMillis: Long, reason: String, fingerprint: String?, language: String): Map<String, Any> =
        buildMap {
            put(PROTOCOL_KEY, PROTOCOL_VERSION)
            put(CUSTODY_KEY, CardLocation.REVOKED.name)
            put(CUSTODY_AT_KEY, custodyAtMillis.toString())
            put(REASON_KEY, reason)
            if (fingerprint != null) put(FINGERPRINT_KEY, fingerprint)
            put(LANGUAGE_KEY, language)
        }

    fun encodeSignOut(custodyAtMillis: Long): Map<String, Any> = mapOf(
        PROTOCOL_KEY to PROTOCOL_VERSION,
        CUSTODY_KEY to WatchSync.SIGNED_OUT,
        CUSTODY_AT_KEY to custodyAtMillis.toString(),
    )

    /** [WatchVerificationRequest] as the watch reads it: url, headers, idField. */
    fun encodeVerification(request: WatchVerificationRequest): Map<String, Any> = mapOf(
        "url" to request.url,
        "headers" to request.headers,
        "idField" to request.installationIdField,
    )

    /** The sign-in, for the watch to make itself: the form POST and the fields of the answer. */
    fun encodeSignIn(request: WatchSignInRequest): Map<String, Any> = buildMap {
        put("url", request.url)
        put("headers", request.headers)
        put("form", request.form)
        put("tokenField", request.tokenField)
        request.expiresField?.let { put("expiresField", it) }
    }

    /** The lease renewal: the fingerprint of the server's id and when the phone last asked. */
    fun encodeAttest(fingerprint: String, verifiedAtMillis: Long, custodyAtMillis: Long): Map<String, Any> = mapOf(
        PROTOCOL_KEY to PROTOCOL_VERSION,
        ATTEST_KEY to CardLocation.WATCH.name,
        CUSTODY_KEY to CardLocation.WATCH.name,
        CUSTODY_AT_KEY to custodyAtMillis.toString(),
        FINGERPRINT_KEY to fingerprint,
        VERIFIED_AT_KEY to verifiedAtMillis.toString(),
    )

    // ── Reading what the watch says ────────────────────────────────

    /** What the watch sent, in the phone's terms. Null for anything that is not one of ours. */
    data class WatchStatement(
        val request: String,
        val deviceId: String?,
        /** The [CardLocation] name, or [WatchSync.SIGNED_OUT], the watch believes. */
        val custody: String?,
        /** The newest custody stamp the watch applied. */
        val custodyAtMillis: Long,
        val returnedInstallationId: String?,
        /** The HTTP status the watch's own verification last got; 0 when it has not tried or did not say. */
        val verifyStatus: Int = 0,
    ) {
        /** The watch's token no longer works: sign in again and send it a fresh request. */
        val needsFreshVerification: Boolean get() = verifyStatus == 401 || verifyStatus == 403
        val isCheckIn: Boolean get() = request == REQUEST_CHECKIN
        val isAcknowledgement: Boolean get() = request == REQUEST_ACK
        val wantsSnapshot: Boolean get() = request == REQUEST_SNAPSHOT
    }

    fun decodeStatement(payload: Map<*, *>): WatchStatement? {
        val request = payload[REQUEST_KEY] as? String ?: return null
        return WatchStatement(
            request = request,
            deviceId = payload[DEVICE_KEY] as? String,
            custody = payload[CUSTODY_KEY] as? String,
            custodyAtMillis = (payload[CUSTODY_AT_KEY] as? String)?.toLongOrNull()
                ?: (payload[CUSTODY_AT_KEY] as? Number)?.toLong() ?: 0L,
            returnedInstallationId = (payload[RETURNED_ID_KEY] as? String)?.takeIf { it.isNotBlank() },
            verifyStatus = (payload[VERIFY_STATUS_KEY] as? Number)?.toInt() ?: 0,
        )
    }
}
