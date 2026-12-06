package app.openmultisport.core.provider.demo

import app.openmultisport.core.model.Place
import app.openmultisport.core.Clock
import app.openmultisport.core.SystemClock
import app.openmultisport.core.model.AssignAccessResult
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceInfo
import app.openmultisport.core.model.DeviceInstallationInfo
import app.openmultisport.core.model.DeviceRegistrationInfo
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.Notification
import app.openmultisport.core.model.NotificationConsents
import app.openmultisport.core.model.NotificationIcon
import app.openmultisport.core.model.NotificationStatus
import app.openmultisport.core.model.PhotoChangeLimitStatus
import app.openmultisport.core.model.PhotoChangeResult
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.SmsCodeResult
import app.openmultisport.core.model.SmsConfirmResult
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
 * demoed before a single packet has been captured - and so every state the
 * real provider can be in is reachable without touching a real account.
 *
 * Account state lives in [DemoBackend], not here, because it has to survive the
 * client being rebuilt. The credential is MultiSport-shaped rather than a
 * TOTP one so the device-binding path the real card depends on - "is the
 * registered installation *this* device?" - is exercised for real; the
 * developer controls on [DemoBackend] drive the states around it.
 *
 * @param thisInstallationId the id this install claims the card with once the
 * setup flow has been walked. A fresh account opens with the card on no device,
 * exactly as the real API greets a new phone.
 */
class DemoProvider(
    private val clock: Clock = SystemClock,
    private val thisInstallationId: String = "demo-00000000-0000-0000-0000-000000000000",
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
        Member(id = "demo-1", firstName = "Kristýna", lastName = "Nováková")

    override suspend fun loadCard(session: Session) = Card(
        id = "demo-card",
        holderName = "Kristýna Nováková",
        displayNumber = "83494289",
        status = CardStatus.ACTIVE,
        planName = "Silver",
                activatedAtMillis = clock.nowMillis() - 365L * 24 * 3_600_000,
        loyaltyEnabled = true,
        productCode = "DEMO_PLUS",
        isVirtualOnly = false,
    )

    /**
     * Whatever install the demo backend has the card registered to - or
     * [CheckInCredential.None] when it is registered nowhere, which is what a
     * card that has never been set up looks like on the real API too.
     */
    override suspend fun loadCredential(session: Session): CheckInCredential {
        val installationId = DemoBackend.virtualAccessInstallationId ?: return CheckInCredential.None
        return CheckInCredential.Multisport(
            symbology = Symbology.QR,
            cardServiceId = 4821,
            installationId = installationId,
            countryCode = "cz",
            countryWindId = 2,
        )
    }

    // No usage in the demo: the card face stays about the card itself, not a
    // visit counter that would only ever show made-up numbers.
    override suspend fun loadUsage(session: Session): UsageSummary? = null

    /** A handful of made-up places around Prague, as the map feed gives them: pins first, names on asking. */
    override suspend fun loadPlaces(): List<Place> = demoPlaces.map { it.copy(name = null, street = null, city = null, detailed = false) }

    override suspend fun loadPlace(id: String): Place? = demoPlaces.firstOrNull { it.id == id }

    private val demoPlaces: List<Place>
        get() = listOf(
            Place("demo-1", id, "Aquapark Vltava", "Nábřežní 12", "Praha 5", "150 00", 50.0712, 14.4098, note = "Pool, sauna"),
            Place("demo-2", id, "Climbing Hall Letná", "Milady Horákové 40", "Praha 7", "170 00", 50.0996, 14.4262, note = "Bouldering, lead climbing"),
            Place("demo-3", id, "Yoga Loft Vinohrady", "Korunní 61", "Praha 2", "120 00", 50.0755, 14.4487, note = "Yoga, pilates"),
            Place("demo-4", id, "Squash Centrum Karlín", "Křižíkova 34", "Praha 8", "186 00", 50.0925, 14.4521, note = "Squash, badminton"),
            Place("demo-5", id, "Fit Studio Brno", "Kounicova 20", "Brno", "602 00", 49.2031, 16.6009, note = "Gym, group classes"),
            // The demo Max Fitness card lists this gym too: one place on two
            // cards, as a chain's gym in a partner network is.
            Place("demo-6", id, "Max Fitness Demo Flora", "Vinohradská 151", "Praha 3", "130 00", 50.0782, 14.4609, note = "Gym"),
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

    override suspend fun loadPhotoVerificationStatus(session: Session): PhotoVerificationStatus? {
        // No virtual card, no face to verify - matches the real provider, which
        // has no installation id to ask about.
        if (DemoBackend.virtualAccessInstallationId == null) return null
        return DemoBackend.photoStatusAt(clock.nowMillis())
    }

    override suspend fun checkFailedVisit(session: Session): FailedVisit? = DemoBackend.takeFailedVisit()

    // ── M5: Notifications ───────────────────────────────────────────

    private val demoNotifications = listOf(
        Notification(1, "Welcome to the demo!", "Your demo account is ready.", icon = NotificationIcon.CARD, status = NotificationStatus.READ),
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

    override suspend fun setNotificationConsents(session: Session, marketing: Boolean?, system: Boolean?) {
        // Null leaves it alone, as on the real one.
        marketing?.let { demoMarketingConsent = it }
        system?.let { demoSystemConsent = it }
    }

    // ── M6: Photo change ────────────────────────────────────────────

    override suspend fun checkPhotoChangeLimit(session: Session) = PhotoChangeLimitStatus.OK

    override suspend fun submitPhotoChange(session: Session, installationId: String?) =
        DemoBackend.submitPhotoChange(clock.nowMillis())

    // ── M7: Device registration (read-only) ─────────────────────────

    override suspend fun checkMatchingDevice(
        session: Session,
        installationId: String?,
        deviceInfo: DeviceInfo,
    ) = DeviceRegistrationInfo(
        hasActiveRegistrations = DemoBackend.virtualAccessInstallationId != null,
        isMatching = DemoBackend.virtualAccessInstallationId == thisInstallationId,
    )

    override suspend fun currentInstallation(session: Session) =
        DeviceInstallationInfo(installationId = DemoBackend.virtualAccessInstallationId)

    override suspend fun isSmsViaEmailAllowed(session: Session) = true

    // ── Card setup - the same three steps as the real provider ──────

    override suspend fun requestSmsCode(
        session: Session,
        phoneNumber: String,
        privacyAccepted: Boolean,
        marketingAccepted: Boolean,
        deviceInfo: DeviceInfo,
    ): SmsCodeResult = DemoBackend.requestSms(phoneNumber)

    override suspend fun confirmSmsCode(
        session: Session,
        phoneNumber: String,
        code: Int,
        installationId: String,
        deviceInfo: DeviceInfo,
    ): SmsConfirmResult = DemoBackend.confirmSms(code, installationId)

    override suspend fun assignVirtualAccess(session: Session, installationId: String): AssignAccessResult =
        DemoBackend.assignVirtualAccess(installationId)
}
