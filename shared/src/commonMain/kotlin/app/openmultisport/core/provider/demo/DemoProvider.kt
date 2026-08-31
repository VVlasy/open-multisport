package app.openmultisport.core.provider.demo

import app.openmultisport.core.Clock
import app.openmultisport.core.SystemClock
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.HmacAlgorithm
import app.openmultisport.core.model.Member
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
}
