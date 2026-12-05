package app.openmultisport.core.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
enum class HmacAlgorithm { SHA1, SHA256 }

/** How the check-in code has to be drawn at the reader. */
@Serializable
enum class Symbology { QR, CODE_128, PDF_417, AZTEC, EAN_13, DATA_MATRIX, TEXT }

@Serializable
enum class CardStatus { ACTIVE, SUSPENDED, EXPIRED, UNKNOWN }

@Serializable
enum class PhotoVerificationStatus { UNVERIFIED, VERIFIED, REJECTED, REVERIFICATION, UNKNOWN }

enum class PhotoChangeLimitStatus { OK, LIMIT_EXCEEDED, TEMPORARY_PROBLEM, UNKNOWN }

enum class PhotoChangeResult { OK, LIMIT_EXCEEDED, INVALID_REQUEST, TEMPORARY_PROBLEM, UNKNOWN }

data class DeviceRegistrationInfo(
    val hasActiveRegistrations: Boolean,
    val isMatching: Boolean,
)

data class DeviceInstallationInfo(
    val installationId: String?,
)

/** Device descriptors the SMS registration calls carry. */
data class DeviceInfo(
    val phoneName: String = "OpenMultisport",
    val osVersionNumber: String = "18.0",
    val phoneBrand: String = "Apple",
    val phoneModel: String = "iPhone",
)

/** `GetSmsVerificationCode` outcome (maps GetSmsVerificationCodeStatus). */
enum class SmsCodeResult { OK, INVALID_PHONE, DEVICE_LIMIT_EXCEEDED, USER_SMS_LIMIT, TEMPORARY_PROBLEM, UNKNOWN }

/** `ConfirmSmsVerificationCode` outcome (maps ConfirmSmsVerificationCodeStatus). */
enum class SmsConfirmResult {
    OK, INVALID_CODE, INVALID_PHONE, INVALID_INSTALLATION,
    PHONE_ON_OTHER_ACCOUNT, DEVICE_LIMIT_EXCEEDED, TEMPORARY_PROBLEM, UNKNOWN
}

/**
 * What the tail of card setup did - see `OpenMultisportClient.finishCardSetup`.
 *
 * The photo and the card move are reported separately because they can differ:
 * the card moving is what setup is for, and a photo that did not take is a
 * thing to retry from the Change photo screen, not a reason to have no card.
 */
data class CardSetupOutcome(
    /** [AssignAccessResult] name, or [NOT_ATTEMPTED] when the photo blocked it. */
    val assignStatus: String,
    /** [PhotoChangeResult] name, or null when no photo was submitted. */
    val photoStatus: String?,
    /** True when the card now belongs to this device. */
    val isSuccess: Boolean,
) {
    /** True when a photo was submitted and the server did not take it. */
    val photoFailed: Boolean get() = photoStatus != null && photoStatus != "OK"

    /** True when the card was never even asked to move, because the photo failed. */
    val blockedByPhoto: Boolean get() = assignStatus == NOT_ATTEMPTED

    companion object {
        /**
         * The card move was not tried. The official app never reaches
         * `AssignVirtualAccess` except after a successful `SubmitPhotoChange`,
         * so neither do we when a photo is part of the run.
         */
        const val NOT_ATTEMPTED = "NOT_ATTEMPTED"
    }
}

/** `AssignVirtualAccess` outcome (maps AssignVirtualAccessStatus). */
enum class AssignAccessResult { OK, INVALID_PARAMETERS, INSTALLATION_NOT_ACTIVE, TEMPORARY_PROBLEM, UNKNOWN }

@Serializable
data class Card(
    val id: String,
    val holderName: String? = null,
    /** Masked for display - never the full number. */
    val displayNumber: String? = null,
    val status: CardStatus = CardStatus.UNKNOWN,
    val planName: String? = null,
    val validUntilMillis: Long? = null,
    val imageUrl: String? = null,
    val photoUrl: String? = null,
    val activatedAtMillis: Long? = null,
    val loyaltyEnabled: Boolean? = null,
    val productCode: String? = null,
    val isVirtualOnly: Boolean? = null,
)

/**
 * What the app needs in order to show a check-in code.
 *
 * The three shapes are deliberately different in what they let the watch do:
 *
 *  - [Static]   a code fixed to the card. The watch can always show it.
 *  - [Rotating] derived from a seed and the clock. The watch can show it
 *               offline and indefinitely, which is the best case.
 *  - [Issued]   minted by the server with an expiry. The watch can only show it
 *               while it is fresh, and needs the phone to get a new one.
 *
 * Which one MultiSport actually uses is what step 3 and step 5 of the capture
 * in docs/SNIFFING.md are for.
 */
@Serializable
sealed interface CheckInCredential {
    val symbology: Symbology

    /**
     * No check-in code. The virtual card is not set up for this device - either
     * it is registered to another device, or nowhere yet. The card screen shows
     * a "set up on this device" prompt instead of a code.
     */
    @Serializable
    @SerialName("none")
    data object None : CheckInCredential {
        override val symbology: Symbology get() = Symbology.TEXT
    }

    @Serializable
    @SerialName("static")
    data class Static(
        override val symbology: Symbology,
        val payload: String,
    ) : CheckInCredential

    @Serializable
    @SerialName("rotating")
    data class Rotating(
        override val symbology: Symbology,
        val secretBase32: String,
        val periodSeconds: Int = 30,
        val digits: Int = 6,
        val algorithm: HmacAlgorithm = HmacAlgorithm.SHA1,
        /** Prefix/suffix the reader expects around the derived digits, if any. */
        val payloadPrefix: String = "",
        val payloadSuffix: String = "",
    ) : CheckInCredential

    @Serializable
    @SerialName("issued")
    data class Issued(
        override val symbology: Symbology,
        val payload: String,
        val issuedAtMillis: Long,
        val validForSeconds: Int,
    ) : CheckInCredential

    /**
     * MultiSport's own visit code, generated on the device once per second.
     *
     * This is a special case of [Rotating] whose algorithm is not TOTP: the
     * payload is a `.`-separated string ending in `:`, and the last field is the
     * 16-byte installation GUID XORed with the current timestamp (see
     * `VisitCode` and docs/API-NOTES.md). It carries no shared secret - every
     * input below is public card data - so the watch can produce a valid,
     * scannable code with only the clock. That is why it is offline-forever.
     *
     * [installationId] must be the GUID the official app registered as the
     * card's virtual-access device (`currentVAPhoneInstallationId`); a code
     * built from any other GUID is rejected at the reader.
     */
    @Serializable
    @SerialName("multisport")
    data class Multisport(
        override val symbology: Symbology = Symbology.QR,
        val cardServiceId: Int,
        val installationId: String,
        val countryCode: String,
        val countryWindId: Int,
    ) : CheckInCredential {
        /** SHA-256 of [installationId] - see [DeviceFingerprint]. */
        val fingerprint: String get() = DeviceFingerprint.of(installationId)

        /** The same card with the id withheld: what a phone keeps once a watch holds the id. */
        fun withheld(): MultisportFingerprint = MultisportFingerprint(
            symbology = symbology,
            cardServiceId = cardServiceId,
            fingerprint = fingerprint,
            countryCode = countryCode,
            countryWindId = countryWindId,
        )
    }

    /**
     * A [Multisport] credential with its installation id replaced by the id's
     * fingerprint.
     *
     * This is the shape the phone caches while the id is on the watch. Every
     * public field of the card is kept, so the credential can be rebuilt on
     * the spot - with no network - the moment the watch hands the id back;
     * but no code can be drawn from it, because the id is the code. The
     * fingerprint is what the drift check compares the server's answer to.
     */
    @Serializable
    @SerialName("multisport_fingerprint")
    data class MultisportFingerprint(
        override val symbology: Symbology = Symbology.QR,
        val cardServiceId: Int,
        val fingerprint: String,
        val countryCode: String,
        val countryWindId: Int,
    ) : CheckInCredential {
        /**
         * The full credential again, given the id the watch returned - or null
         * when that id is not the one this fingerprint was taken from, in
         * which case the caller has been handed somebody else's id.
         */
        fun restored(installationId: String): Multisport? {
            if (!DeviceFingerprint.matches(fingerprint, installationId)) return null
            return Multisport(
                symbology = symbology,
                cardServiceId = cardServiceId,
                installationId = DeviceFingerprint.canonical(installationId),
                countryCode = countryCode,
                countryWindId = countryWindId,
            )
        }
    }

    companion object {
        /**
         * The fingerprint of the device a credential is bound to, for the two
         * shapes that have one. The comparison every drift check makes is
         * between fingerprints, so a credential that still carries its id in
         * clear and one that does not can be compared with each other.
         */
        fun fingerprintOf(credential: CheckInCredential): String? = when (credential) {
            is Multisport -> credential.fingerprint
            is MultisportFingerprint -> credential.fingerprint
            else -> null
        }
    }
}

/** A credential resolved against a point in time - this is what gets drawn. */
data class RenderedCode(
    val payload: String,
    val symbology: Symbology,
    /** Null when the code does not expire. */
    val secondsRemaining: Int?,
    val expiresAtMillis: Long?,
    /** True when the code is past its validity and needs a refresh to be trusted. */
    val isStale: Boolean,
)
