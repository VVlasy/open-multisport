package app.openmultisport.core.provider

import app.openmultisport.core.model.Place
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.Notification
import app.openmultisport.core.model.NotificationConsents
import app.openmultisport.core.model.AssignAccessResult
import app.openmultisport.core.model.DeviceInfo
import app.openmultisport.core.model.DeviceInstallationInfo
import app.openmultisport.core.model.DeviceRegistrationInfo
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.SmsCodeResult
import app.openmultisport.core.model.SmsConfirmResult
import app.openmultisport.core.model.PhotoChangeLimitStatus
import app.openmultisport.core.model.PhotoChangeResult
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.UsageSummary
import app.openmultisport.core.model.Visit

/**
 * The seam between the app and whatever backend it is talking to.
 *
 * Every screen in the app is written against this interface, never against
 * MultiSport specifically. That is what lets the project ship with a provider
 * anyone can run (`DemoProvider`, and later a self-hosted one) while the
 * MultiSport provider stays a personal-use module - see docs/APPSTORE.md.
 */
interface SportsProvider {
    val id: String
    val displayName: String
    val capabilities: ProviderCapabilities

    suspend fun signIn(request: SignInRequest): Session

    /** Returns a session that is valid, refreshing it if the provider supports that. */
    suspend fun refreshSession(session: Session): Session

    suspend fun loadMember(session: Session): Member?

    suspend fun loadCard(session: Session): Card

    suspend fun loadCredential(session: Session): CheckInCredential

    suspend fun loadUsage(session: Session): UsageSummary?

    suspend fun loadVisits(session: Session, page: Int = 0, pageSize: Int = 20): List<Visit>

    suspend fun signOut(session: Session) {}

    // ── Card setup for the "generate new device id" mode (MUTATING) ──────
    // Register a fresh install id via SMS, then claim virtual access for it.
    // Defaults are no-ops so providers that don't support setup need nothing.

    suspend fun requestSmsCode(
        session: Session,
        phoneNumber: String,
        privacyAccepted: Boolean,
        marketingAccepted: Boolean,
        deviceInfo: DeviceInfo,
    ): SmsCodeResult = SmsCodeResult.UNKNOWN

    suspend fun confirmSmsCode(
        session: Session,
        phoneNumber: String,
        code: Int,
        installationId: String,
        deviceInfo: DeviceInfo,
    ): SmsConfirmResult = SmsConfirmResult.UNKNOWN

    suspend fun assignVirtualAccess(session: Session, installationId: String): AssignAccessResult =
        AssignAccessResult.UNKNOWN

    /**
     * Authoritative server time in epoch millis, or null when the provider has
     * no way to supply it. Used to keep a clock-derived code (see
     * `CheckInCredential.Multisport`) aligned with the server's second even if
     * the device clock drifts. Best-effort: callers fall back to the device
     * clock, which is exactly the offline case such a code is built to survive.
     */
    suspend fun serverTimeMillis(): Long? = null

    suspend fun loadPhotoVerificationStatus(session: Session): PhotoVerificationStatus? = null

    /**
     * The member's photo itself, base64-encoded, for a service that sends the
     * picture with the profile rather than a link to it (a link goes in
     * `Card.photoUrl`). Null for every other service, and when there is none.
     */
    suspend fun loadMemberPhoto(session: Session): String? = null

    /** True when the photo [loadMemberPhoto] gives is one the service's staff have yet to approve. */
    suspend fun isMemberPhotoAwaitingApproval(session: Session): Boolean = false

    // ── Failed visits ────────────────────────────────────────────────
    /**
     * A check-in a reader has just refused, or null - the normal answer.
     *
     * The official app asks every three seconds for as long as the code is on
     * screen, which is the only way a member learns why a turnstile said no:
     * the code itself looks the same either way. Providers with no such
     * signal keep the default.
     */
    suspend fun checkFailedVisit(session: Session): FailedVisit? = null

    // ── Photo change ─────────────────────────────────────────────────
    suspend fun checkPhotoChangeLimit(session: Session): PhotoChangeLimitStatus = PhotoChangeLimitStatus.UNKNOWN

    /**
     * Records a photo change against an installation.
     *
     * [installationId] is the install the photo belongs to. During card setup
     * that is the id being registered, which the server does not point at yet -
     * so it has to be passed in. Null means "whichever install the server has",
     * which is right everywhere else.
     */
    suspend fun submitPhotoChange(
        session: Session,
        installationId: String? = null,
    ): PhotoChangeResult = PhotoChangeResult.UNKNOWN

    // ── Device registration (read-only) ───────────────────────────────
    /**
     * @param installationId the install to ask about. The official app sends
     * its own local id - asking whether the *registered* device matches the
     * registered device can only ever answer yes. Null falls back to the
     * server's, which is right in copy mode, where this device has no id of
     * its own.
     */
    suspend fun checkMatchingDevice(
        session: Session,
        installationId: String? = null,
        deviceInfo: DeviceInfo = DeviceInfo(),
    ): DeviceRegistrationInfo? = null
    suspend fun currentInstallation(session: Session): DeviceInstallationInfo? = null
    suspend fun isSmsViaEmailAllowed(session: Session): Boolean? = null

    // ── Notifications ───────────────────────────────────────────────
    /**
     * Every place this card gets you into, for a map. Needs no session: a
     * service's places are public. May be the bare map feed - coordinates and
     * an id - with [Place.detailed] false; [loadPlace] fills one in. Empty
     * for a service that lists none.
     */
    suspend fun loadPlaces(): List<Place> = emptyList()

    /** One place in full - its name, address, contacts. Null when the service cannot say. */
    suspend fun loadPlace(id: String): Place? = null

    suspend fun loadNotifications(session: Session, days: Int = 30): List<Notification> = emptyList()
    suspend fun unseenNotificationCount(session: Session): Int = 0
    suspend fun markNotificationsRead(session: Session, ids: List<Int>) {}
    suspend fun loadNotificationConsents(session: Session): NotificationConsents? = null
    /**
     * @param marketing / @param system null leaves that consent as it is, which
     * is what the official app sends when it is registering a device token
     * rather than recording a decision the member made.
     */
    suspend fun setNotificationConsents(session: Session, marketing: Boolean?, system: Boolean?) {}
}

data class ProviderCapabilities(
    /**
     * True when a code can be produced with no network at all. Decides whether
     * the watch app can stand on its own - see docs/WATCH.md.
     */
    val offlineCode: Boolean,
    val visitHistory: Boolean,
    val usageSummary: Boolean,
    val sessionRefresh: Boolean,
)

data class SignInRequest(
    val identifier: String,
    val secret: String,
    /** Some APIs bind the token to a device id; the client generates one once. */
    val deviceId: String? = null,
)

open class ProviderException(
    val reason: FailureReason,
    message: String,
    cause: Throwable? = null,
) : Exception(message, cause)

class ProviderAuthException(message: String, cause: Throwable? = null) :
    ProviderException(FailureReason.AUTH_REQUIRED, message, cause)

class ProviderNotSupportedException(message: String) :
    ProviderException(FailureReason.NOT_SUPPORTED, message)

/** The endpoint answered in a shape the client did not expect - time to re-sniff. */
class ProviderProtocolException(message: String, cause: Throwable? = null) :
    ProviderException(FailureReason.PROTOCOL, message, cause)
