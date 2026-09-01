package app.openmultisport.core.provider.demo

import app.openmultisport.core.Clock
import app.openmultisport.core.SystemClock
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceInstallationInfo
import app.openmultisport.core.model.DeviceRegistrationInfo
import app.openmultisport.core.model.HmacAlgorithm
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.Notification
import app.openmultisport.core.model.NotificationConsents
import app.openmultisport.core.model.NotificationIcon
import app.openmultisport.core.model.NotificationStatus
import app.openmultisport.core.model.PhotoChangeLimitStatus
import app.openmultisport.core.model.PhotoChangeResult
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.model.UsageSummary
import app.openmultisport.core.model.Visit
import app.openmultisport.core.model.VisitStatus
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.provider.ProviderCapabilities
import app.openmultisport.core.provider.SignInRequest
import app.openmultisport.core.provider.SportsProvider

/**
 * A provider that needs no backend.
 *
 * It exists so the phone and watch apps can be built, run, screenshotted and
 * demoed before a single packet has been captured - and so the offline code
 * path is exercised for real, since the demo credential rotates exactly like a
 * TOTP-style one would.
 */
class DemoProvider(
    private val clock: Clock = SystemClock,
) : SportsProvider {

    override val id: String = "demo"
    override val displayName: String = "Demo"
    override val capabilities = ProviderCapabilities(
        offlineCode = true,
        visitHistory = true,
        usageSummary = true,
        sessionRefresh = true,
    )

    override suspend fun signIn(request: SignInRequest): Session {
        if (request.identifier.isBlank()) throw ProviderAuthException("Enter any email to sign in to the demo")
        return Session(
            accessToken = "demo-token",
            refreshToken = "demo-refresh",
            expiresAtMillis = clock.nowMillis() + 3_600_000,
            extras = mapOf("memberId" to "demo-1"),
        )
    }

    override suspend fun refreshSession(session: Session): Session =
        session.copy(expiresAtMillis = clock.nowMillis() + 3_600_000)

    override suspend fun loadMember(session: Session) =
        Member(id = "demo-1", firstName = "Demo", lastName = "User")

    override suspend fun loadCard(session: Session) = Card(
        id = "demo-card",
        holderName = "Demo User",
        displayNumber = "•••• •••• •••• 4821",
        status = CardStatus.ACTIVE,
        planName = "Demo Plus",
        validUntilMillis = clock.nowMillis() + 90L * 24 * 3_600_000,
        activatedAtMillis = clock.nowMillis() - 365L * 24 * 3_600_000,
        loyaltyEnabled = true,
        productCode = "DEMO_PLUS",
        isVirtualOnly = false,
    )

    override suspend fun loadCredential(session: Session): CheckInCredential =
        CheckInCredential.Rotating(
            symbology = Symbology.QR,
            // "openmultisportdemo" in base32; fixed so demo screenshots are stable.
            secretBase32 = "N5YGK3TNOVWHI2LTOBXXE5DEMVWW6===",
            periodSeconds = 60,
            digits = 8,
            algorithm = HmacAlgorithm.SHA1,
            payloadPrefix = "OMS-",
        )

    override suspend fun loadUsage(session: Session) = UsageSummary(
        periodStartMillis = clock.nowMillis() - 20L * 24 * 3_600_000,
        periodEndMillis = clock.nowMillis() + 10L * 24 * 3_600_000,
        visitsUsed = 7,
        visitsAllowed = 12,
    )

    override suspend fun loadVisits(session: Session, page: Int, pageSize: Int): List<Visit> {
        if (page > 0) return emptyList()
        val day = 24L * 3_600_000
        val now = clock.nowMillis()
        return listOf(
            Visit("v1", "City Gym", "Praha", now - 1 * day, "Gym", VisitStatus.ACCEPTED),
            Visit("v2", "Aquapark Nord", "Praha", now - 3 * day, "Swimming", VisitStatus.ACCEPTED),
            Visit("v3", "Yoga Loft", "Brno", now - 6 * day, "Class", VisitStatus.ACCEPTED),
            Visit("v4", "Climbing Base", "Praha", now - 9 * day, "Climbing", VisitStatus.ACCEPTED),
            Visit("v5", "City Gym", "Praha", now - 12 * day, "Gym", VisitStatus.REJECTED),
        ).take(pageSize)
    }

    // ── M4: Photo verification ──────────────────────────────────────

    override suspend fun loadPhotoVerificationStatus(session: Session) =
        PhotoVerificationStatus.VERIFIED

    // ── M5: Notifications ───────────────────────────────────────────

    private val demoNotifications = listOf(
        Notification(1, "Welcome to OpenMultisport!", "Your demo account is ready.", icon = NotificationIcon.CARD, status = NotificationStatus.READ),
        Notification(2, "New partner gym", "City Gym Praha is now available.", icon = NotificationIcon.PIN, status = NotificationStatus.UNSEEN),
        Notification(3, "Loyalty reward", "You earned 50 bonus points.", icon = NotificationIcon.STAR, status = NotificationStatus.UNSEEN),
        Notification(4, "Special offer", "20% off swimming this weekend.", link = "https://example.com/offer", icon = NotificationIcon.DISCOUNT, status = NotificationStatus.SEEN),
    )
    private var demoMarketingConsent = true
    private var demoSystemConsent = true

    override suspend fun loadNotifications(session: Session, days: Int): List<Notification> = demoNotifications

    override suspend fun unseenNotificationCount(session: Session): Int =
        demoNotifications.count { it.status == NotificationStatus.UNSEEN }

    override suspend fun markNotificationsRead(session: Session, ids: List<Int>) {}

    override suspend fun loadNotificationConsents(session: Session) =
        NotificationConsents(marketing = demoMarketingConsent, system = demoSystemConsent)

    override suspend fun setNotificationConsents(session: Session, marketing: Boolean, system: Boolean) {
        demoMarketingConsent = marketing
        demoSystemConsent = system
    }

    // ── M6: Photo change ────────────────────────────────────────────

    override suspend fun checkPhotoChangeLimit(session: Session) = PhotoChangeLimitStatus.OK

    override suspend fun submitPhotoChange(session: Session) = PhotoChangeResult.OK

    // ── M7: Device registration (read-only) ─────────────────────────

    override suspend fun checkMatchingDevice(session: Session) =
        DeviceRegistrationInfo(hasActiveRegistrations = true, isMatching = true)

    override suspend fun currentInstallation(session: Session) =
        DeviceInstallationInfo(installationId = "demo-00000000-0000-0000-0000-000000000000")

    override suspend fun isSmsViaEmailAllowed(session: Session) = true
}
