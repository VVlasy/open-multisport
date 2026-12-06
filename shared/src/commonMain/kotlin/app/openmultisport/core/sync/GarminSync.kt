package app.openmultisport.core.sync

import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential

/**
 * The phone-to-Garmin contract, in one place so both phone apps build the
 * same messages and the watch reads one shape.
 *
 * A Garmin is a mirror like every other watch: each sync carries the card and
 * the credential the code is drawn from, stamped with the phone's stored
 * custody stamp; a revoke or a sign-out takes them away again. Nothing moves
 * to the watch exclusively, and nothing comes back from it.
 *
 * Connect IQ carries dictionaries of numbers, strings, booleans and nested
 * dictionaries, and nothing bigger than a few kilobytes comfortably - so the
 * watch gets a compact card, not the snapshot JSON the other watches get.
 * Every stamp is a decimal string of epoch millis: the Connect IQ bridge's
 * handling of 64-bit numbers differs between the two phone SDKs, and a
 * custody stamp that arrived truncated would be a custody stamp from 1970.
 *
 * The keys mirror [WatchSync] where the idea is the same (`custody`,
 * `custodyAt`, `reason`) so the watch receivers read as one design.
 */
object GarminSync {

    /**
     * The watch app's Connect IQ id, from `garminApp/manifest.xml`. The phone
     * addresses the watch app by it; the two must never drift apart.
     */
    const val APP_ID: String = "4f0e4b7a2d1c4e0f9b7a6c5d3e2f1a0b"

    /**
     * The Garmin wire's own version, separate from [WatchSync]'s. 3 was the
     * single-device protocol of the 1.3 betas; 4 is the mirror. A watch on 3
     * reads a 4 message as newer and keeps what it has, rather than half-read it.
     */
    const val PROTOCOL_VERSION: Int = 4

    const val PROTOCOL_KEY: String = "protocol"
    const val CUSTODY_KEY: String = "custody"
    const val CUSTODY_AT_KEY: String = "custodyAt"
    const val CREDENTIAL_KEY: String = "credential"
    const val CARD_KEY: String = "card"
    const val REASON_KEY: String = "reason"
    const val LANGUAGE_KEY: String = "lang"
    const val DEVELOPER_KEY: String = "developer"

    // ── Watch → phone ──────────────────────────────────────────────
    const val REQUEST_KEY: String = "request"
    const val DEVICE_KEY: String = "device"
    const val HAS_PHOTO_KEY: String = "hasPhoto"
    const val HAS_ART_KEY: String = "hasArt"

    const val REQUEST_CHECKIN: String = "checkin"
    const val REQUEST_ACK: String = "ack"
    const val REQUEST_SNAPSHOT: String = "snapshot"

    /** The card's public fields, as the watch draws them. No id in here. */
    fun card(snapshot: CardSnapshot): Map<String, Any> {
        val out = mutableMapOf<String, Any>(
            "number" to (snapshot.card.displayNumber ?: ""),
            "plan" to (snapshot.card.planName ?: ""),
            "holder" to (snapshot.card.holderName ?: snapshot.member?.displayName ?: ""),
            "active" to (snapshot.card.status == CardStatus.ACTIVE),
        )
        (snapshot.credential as? CheckInCredential.Multisport)?.let { credential ->
            out["cardServiceId"] = credential.cardServiceId
            out["countryCode"] = credential.countryCode
            out["countryWindId"] = credential.countryWindId
        }
        return out
    }

    /**
     * What the code is drawn from - a MultiSport installation id, or a Max
     * Fitness member id - or null when the snapshot has neither; then the sync
     * leaves the watch nothing to draw from, which is the truth.
     */
    fun credential(snapshot: CardSnapshot): Map<String, Any>? {
        // A Max Fitness card's code is an encrypted token the watch builds
        // from the member id and its clock - see MaxFitnessQr, and its Monkey
        // C twin in garminApp/source/MaxFitnessQr.mc.
        (snapshot.credential as? CheckInCredential.MaxFitness)?.let { maxFitness ->
            if (maxFitness.memberId.isBlank()) return null
            return mapOf("memberId" to maxFitness.memberId)
        }
        val credential = snapshot.credential as? CheckInCredential.Multisport ?: return null
        if (credential.installationId.isBlank()) return null
        return mapOf(
            "cardServiceId" to credential.cardServiceId,
            // Canonical lowercase, as the server spells it.
            "installationId" to credential.installationId.lowercase(),
            "countryCode" to credential.countryCode,
            "countryWindId" to credential.countryWindId,
        )
    }

    /**
     * The sync: the card is on the phone, and this watch shows it too.
     * Stamped with the phone's *stored* custody stamp - syncs are state, not
     * news - so a revoke or a sign-out sent later always wins over it.
     */
    fun encodeSync(snapshot: CardSnapshot, custodyAtMillis: Long, language: String): Map<String, Any> = buildMap {
        put(PROTOCOL_KEY, PROTOCOL_VERSION)
        put(CUSTODY_KEY, CardLocation.PHONE.name)
        put(CUSTODY_AT_KEY, custodyAtMillis.toString())
        put(CARD_KEY, card(snapshot))
        credential(snapshot)?.let { put(CREDENTIAL_KEY, it) }
        put(LANGUAGE_KEY, language)
        putAll(details(snapshot))
    }

    /**
     * The profile's small print, with every sync: the card's status by name,
     * the photo's standing (a rejected or unchecked photo withholds the code
     * on the watch, as on the other watches), and the visits this period.
     */
    fun details(snapshot: CardSnapshot): Map<String, Any> = buildMap {
        put("cardStatus", snapshot.card.status.name)
        snapshot.photoVerificationStatus?.let { put("photoStatus", it.name) }
        snapshot.usage?.let { usage ->
            put("visitsUsed", usage.visitsUsed)
            usage.visitsRemaining?.let { put("visitsRemaining", it) }
        }
    }

    /** The card is not usable here: activated on another device, or not set up. Fresh stamp. */
    fun encodeRevoke(custodyAtMillis: Long, reason: String, language: String): Map<String, Any> = mapOf(
        PROTOCOL_KEY to PROTOCOL_VERSION,
        CUSTODY_KEY to CardLocation.REVOKED.name,
        CUSTODY_AT_KEY to custodyAtMillis.toString(),
        REASON_KEY to reason,
        LANGUAGE_KEY to language,
    )

    /** The account is gone: the watch keeps nothing. Fresh stamp. */
    fun encodeSignOut(custodyAtMillis: Long): Map<String, Any> = mapOf(
        PROTOCOL_KEY to PROTOCOL_VERSION,
        CUSTODY_KEY to WatchSync.SIGNED_OUT,
        CUSTODY_AT_KEY to custodyAtMillis.toString(),
    )

    // ── Reading what the watch says ────────────────────────────────

    /** What the watch sent, in the phone's terms. */
    data class WatchStatement(
        val request: String,
        val deviceId: String?,
        /** The [CardLocation] name, or [WatchSync.SIGNED_OUT], the watch believes. */
        val custody: String?,
        /** The newest custody stamp the watch applied. */
        val custodyAtMillis: Long,
        /** False when the watch said it has no photo: the phone sends one. */
        val hasPhoto: Boolean = true,
        /** False when the watch said it has no card art: the phone sends it. */
        val hasArt: Boolean = true,
    ) {
        val isCheckIn: Boolean get() = request == REQUEST_CHECKIN
        val isAcknowledgement: Boolean get() = request == REQUEST_ACK
        val wantsSnapshot: Boolean get() = request == REQUEST_SNAPSHOT
    }

    /** Null for anything that is not one of ours. */
    fun decodeStatement(payload: Map<*, *>): WatchStatement? {
        val request = payload[REQUEST_KEY] as? String ?: return null
        return WatchStatement(
            request = request,
            deviceId = payload[DEVICE_KEY] as? String,
            custody = payload[CUSTODY_KEY] as? String,
            custodyAtMillis = (payload[CUSTODY_AT_KEY] as? String)?.toLongOrNull()
                ?: (payload[CUSTODY_AT_KEY] as? Number)?.toLong() ?: 0L,
            hasPhoto = payload[HAS_PHOTO_KEY] != false,
            hasArt = payload[HAS_ART_KEY] != false,
        )
    }
}
