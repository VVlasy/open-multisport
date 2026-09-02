package app.openmultisport.core.provider.demo

import app.openmultisport.core.model.AssignAccessResult
import app.openmultisport.core.model.PhotoChangeResult
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.SmsCodeResult
import app.openmultisport.core.model.SmsConfirmResult

/**
 * The demo provider's stand-in for the MultiSport backend.
 *
 * A singleton because it plays the part of a *server*: rebuilding the client -
 * switching provider, flipping the login device mode - must not quietly reset
 * the account, any more than reinstalling an app resets a real one. It lives
 * for the process only; nothing here is persisted.
 *
 * It models exactly the account state these flows turn on:
 *
 *  - which installation the virtual card is registered to, if any
 *  - which installations have passed SMS verification and may claim it
 *  - the photo's verification status
 *
 * Everything under "developer controls" exists so the phone- and watch-side
 * behaviour can be driven from the app without touching a real account: put
 * the card on someone else's device, take it away entirely, put the photo back
 * in review, approve it.
 */
object DemoBackend {

    /** The id the demo hands out for "some other phone". */
    val OTHER_DEVICE_ID = "00000000-0000-0000-0000-0000000000ff"

    /** The code the demo's "SMS" always contains. Shown in the setup screen. */
    val SMS_CODE = 123456

    /**
     * Where the virtual card lives. Null means it was never set up anywhere,
     * which is the state a brand-new MultiSport card is in.
     */
    var virtualAccessInstallationId: String? = null
        private set

    /** Installs that have confirmed an SMS code and may claim the card. */
    private val registeredInstallations = mutableSetOf<String>()

    var photoStatus: PhotoVerificationStatus = PhotoVerificationStatus.VERIFIED
        private set

    /** True once [requestSms] has been called and the code is still unused. */
    private var smsOutstanding = false

    /**
     * When the pending photo was submitted, so the demo can approve it on its
     * own after a minute - the way a reviewer at a desk eventually would.
     * `null` when nothing is waiting.
     */
    var photoSubmittedAtMillis: Long? = null
        private set

    /** Milliseconds a submitted photo waits in review before it self-approves. */
    const val PHOTO_REVIEW_MILLIS: Long = 60_000

    /**
     * Makes the next photo change come back refused.
     *
     * Worth having because a refused photo is not a cosmetic failure: the
     * official app reaches `AssignVirtualAccess` only after `SubmitPhotoChange`
     * succeeds, so this is what stops a card moving mid-setup.
     */
    var refusePhotoChange: Boolean = false

    /** So the first run of the demo shows a working card rather than a prompt. */
    private var seeded = false

    /**
     * Gives a fresh demo account the card, on the device that asked first.
     *
     * Without this the demo would open on "set up your virtual card", which is
     * a state worth testing but a poor front door. Deliberately once-only: the
     * developer controls below are how you get back to an unset card, and a
     * re-seed would undo them on the next refresh.
     */
    fun seedIfUntouched(installationId: String) {
        if (seeded) return
        seeded = true
        virtualAccessInstallationId = installationId
        registeredInstallations += installationId
    }

    // ── Developer controls ────────────────────────────────────────────

    /** Mimics the member setting the card up on a different phone. */
    fun moveCardToAnotherDevice() {
        seeded = true
        virtualAccessInstallationId = OTHER_DEVICE_ID
        registeredInstallations.clear()
        registeredInstallations += OTHER_DEVICE_ID
    }

    /** Mimics a card that has never been virtualised - the skip / new-card state. */
    fun clearVirtualAccess() {
        seeded = true
        virtualAccessInstallationId = null
        registeredInstallations.clear()
    }

    /** Mimics the reviewer approving the submitted photo. */
    fun approvePhoto() {
        photoStatus = PhotoVerificationStatus.VERIFIED
        photoSubmittedAtMillis = null
    }

    /** Mimics a photo sitting in review. */
    fun holdPhotoForReview() {
        photoStatus = PhotoVerificationStatus.UNVERIFIED
    }

    /** Mimics the reviewer turning the photo down. */
    fun rejectPhoto() {
        photoStatus = PhotoVerificationStatus.REJECTED
    }

    /** Back to a fresh, unseeded account. */
    fun reset() {
        seeded = false
        virtualAccessInstallationId = null
        registeredInstallations.clear()
        photoStatus = PhotoVerificationStatus.VERIFIED
        smsOutstanding = false
        refusePhotoChange = false
        photoSubmittedAtMillis = null
    }

    /** One line for the developer screen, so the state is never a guess. */
    fun describe(localInstallationId: String): String = when (val id = virtualAccessInstallationId) {
        null -> "Card not set up on any device"
        localInstallationId -> "Card registered to this device"
        OTHER_DEVICE_ID -> "Card registered to another device"
        else -> "Card registered to $id"
    }

    // ── Server operations the provider forwards to ────────────────────

    fun requestSms(phoneNumber: String): SmsCodeResult {
        if (phoneNumber.filter { it.isDigit() }.length < 6) return SmsCodeResult.INVALID_PHONE
        smsOutstanding = true
        return SmsCodeResult.OK
    }

    fun confirmSms(code: Int, installationId: String): SmsConfirmResult {
        if (!smsOutstanding) return SmsConfirmResult.TEMPORARY_PROBLEM
        if (code != SMS_CODE) return SmsConfirmResult.INVALID_CODE
        smsOutstanding = false
        registeredInstallations += installationId
        return SmsConfirmResult.OK
    }

    /** The call that actually moves the card. Registration first, as on the real API. */
    fun assignVirtualAccess(installationId: String): AssignAccessResult {
        if (installationId !in registeredInstallations) return AssignAccessResult.INSTALLATION_NOT_ACTIVE
        seeded = true
        virtualAccessInstallationId = installationId
        return AssignAccessResult.OK
    }

    /**
     * A photo change puts the card back in review, the way the real one does.
     * Use [approvePhoto] to play the reviewer.
     */
    fun submitPhotoChange(submittedAtMillis: Long): PhotoChangeResult {
        if (refusePhotoChange) return PhotoChangeResult.LIMIT_EXCEEDED
        photoStatus = PhotoVerificationStatus.UNVERIFIED
        photoSubmittedAtMillis = submittedAtMillis
        return PhotoChangeResult.OK
    }

    /**
     * The photo status as of [nowMillis], self-approving a pending one that has
     * waited out [PHOTO_REVIEW_MILLIS]. So a photo submitted in the demo (or by
     * a reviewer) comes back approved a minute later without anyone pressing a
     * developer button.
     */
    fun photoStatusAt(nowMillis: Long): PhotoVerificationStatus {
        val submitted = photoSubmittedAtMillis
        if (photoStatus == PhotoVerificationStatus.UNVERIFIED && submitted != null &&
            nowMillis - submitted >= PHOTO_REVIEW_MILLIS
        ) {
            photoStatus = PhotoVerificationStatus.VERIFIED
            photoSubmittedAtMillis = null
        }
        return photoStatus
    }

    fun isRegistered(installationId: String): Boolean = installationId in registeredInstallations
}
