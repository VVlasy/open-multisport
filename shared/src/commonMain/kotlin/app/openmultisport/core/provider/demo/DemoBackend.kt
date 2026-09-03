package app.openmultisport.core.provider.demo

import app.openmultisport.core.model.AssignAccessResult
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.PhotoChangeResult
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.SmsCodeResult
import app.openmultisport.core.model.SmsConfirmResult
import app.openmultisport.core.store.SecureStore
import app.openmultisport.core.store.StoreKeys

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
    /**
     * Durable storage, so the demo behaves like the server it stands in for:
     * a real registration survives the app being killed, and so does this one.
     * Without it, every relaunch was a fresh account - the card vanished and
     * the photo status reset, on the phone only, while the watch (which keeps
     * its own files) still remembered. Attached by whoever builds the client;
     * tests that never attach get the old in-memory behaviour.
     */
    private var backing: SecureStore? = null

    fun attach(store: SecureStore) {
        backing = store
        val saved = store.read(StoreKeys.DEMO_BACKEND) ?: return
        val parts = saved.split("|")
        if (parts.size < 4) return
        virtualAccessInstallationId = parts[0].ifEmpty { null }
        registeredInstallations.clear()
        registeredInstallations += parts[1].split(",").filter { it.isNotEmpty() }
        photoStatus = PhotoVerificationStatus.entries.firstOrNull { it.name == parts[2] }
            ?: PhotoVerificationStatus.VERIFIED
        photoSubmittedAtMillis = parts[3].toLongOrNull()
    }

    private fun persist() {
        backing?.write(
            StoreKeys.DEMO_BACKEND,
            listOf(
                virtualAccessInstallationId ?: "",
                registeredInstallations.joinToString(","),
                photoStatus.name,
                photoSubmittedAtMillis?.toString() ?: "",
            ).joinToString("|"),
        )
    }

    /** Test-only: drops the memory but not the store, like a process death. */
    fun simulateRelaunchForTest() {
        virtualAccessInstallationId = null
        registeredInstallations.clear()
        photoStatus = PhotoVerificationStatus.VERIFIED
        photoSubmittedAtMillis = null
    }

    /** Test-only: back to the unattached, purely in-memory behaviour. */
    fun detachForTest() {
        backing = null
    }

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

    /**
     * What the demo's readers say the next time the card screen asks. One
     * shot, and in memory only: the server's own semantics are uncaptured,
     * and the official app stops asking after the first answer anyway.
     */
    var pendingFailedVisit: FailedVisit? = null
        private set

    // ── Developer controls ────────────────────────────────────────────

    /** Mimics a reader turning the member away, in the words a real one uses. */
    fun refuseNextVisit() {
        pendingFailedVisit = FailedVisit(
            title = "Entry refused",
            content = "This card has already been used at this facility today. " +
                "One visit per facility per day.",
            registrationStatus = "DEMO",
        )
    }

    /** What the demo provider hands the poll: the pending refusal, once. */
    fun takeFailedVisit(): FailedVisit? = pendingFailedVisit.also { pendingFailedVisit = null }

    /** Mimics the member setting the card up on a different phone. */
    fun moveCardToAnotherDevice() {
        virtualAccessInstallationId = OTHER_DEVICE_ID
        registeredInstallations.clear()
        registeredInstallations += OTHER_DEVICE_ID
        persist()
    }

    /** Mimics a card that has never been virtualised - the skip / new-card state. */
    fun clearVirtualAccess() {
        virtualAccessInstallationId = null
        registeredInstallations.clear()
        persist()
    }

    /** Mimics the reviewer approving the submitted photo. */
    fun approvePhoto() {
        photoStatus = PhotoVerificationStatus.VERIFIED
        photoSubmittedAtMillis = null
        persist()
    }

    /** Mimics a photo sitting in review. */
    fun holdPhotoForReview() {
        photoStatus = PhotoVerificationStatus.UNVERIFIED
        persist()
    }

    /** Mimics the reviewer turning the photo down. */
    fun rejectPhoto() {
        photoStatus = PhotoVerificationStatus.REJECTED
        persist()
    }

    /** Back to a fresh, unseeded account. */
    fun reset() {
        virtualAccessInstallationId = null
        registeredInstallations.clear()
        photoStatus = PhotoVerificationStatus.VERIFIED
        smsOutstanding = false
        refusePhotoChange = false
        pendingFailedVisit = null
        photoSubmittedAtMillis = null
        backing?.delete(StoreKeys.DEMO_BACKEND)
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
        persist()
        return SmsConfirmResult.OK
    }

    /** The call that actually moves the card. Registration first, as on the real API. */
    fun assignVirtualAccess(installationId: String): AssignAccessResult {
        if (installationId !in registeredInstallations) return AssignAccessResult.INSTALLATION_NOT_ACTIVE
        virtualAccessInstallationId = installationId
        persist()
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
        persist()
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
            persist()
        }
        return photoStatus
    }

    fun isRegistered(installationId: String): Boolean = installationId in registeredInstallations
}
