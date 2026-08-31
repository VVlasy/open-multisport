package app.openmultisport.core.provider.seed

import app.openmultisport.core.Clock
import app.openmultisport.core.SystemClock
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.model.UsageSummary
import app.openmultisport.core.model.Visit
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.provider.ProviderCapabilities
import app.openmultisport.core.provider.SignInRequest
import app.openmultisport.core.provider.SportsProvider

/**
 * A provider that needs no backend but produces a *real* MultiSport check-in
 * code, from card values captured once from your own account.
 *
 * It exists to test the recovered [app.openmultisport.core.code.VisitCode]
 * generator on a real device and watch before the live MultiSport API is
 * wired: sign-in is a no-op, and the credential it returns is the genuine
 * [CheckInCredential.Multisport] built from the values below. Because those
 * values are personal (they identify your card), they are supplied at runtime
 * by the host app - never hard-coded here or committed.
 *
 * The generated code is valid only while [installationId] matches the GUID your
 * official app registered as the card's virtual-access device.
 */
class SeededMultisportProvider(
    private val cardServiceId: Int,
    private val installationId: String,
    private val countryCode: String,
    private val countryWindId: Int,
    private val holderName: String? = null,
    private val cardDisplayNumber: String? = null,
    private val planName: String? = null,
    private val clock: Clock = SystemClock,
) : SportsProvider {

    override val id: String = "multisport-seed"
    override val displayName: String = "MultiSport (seeded)"
    override val capabilities = ProviderCapabilities(
        offlineCode = true,
        visitHistory = false,
        usageSummary = false,
        sessionRefresh = false,
    )

    override suspend fun signIn(request: SignInRequest): Session {
        if (cardServiceId <= 0 || installationId.isBlank()) {
            throw ProviderAuthException("Seed the card values in Settings first")
        }
        return Session(
            accessToken = "seed",
            expiresAtMillis = clock.nowMillis() + 365L * 24 * 3_600_000,
            extras = mapOf("memberId" to "seed"),
        )
    }

    override suspend fun refreshSession(session: Session): Session = session

    override suspend fun loadMember(session: Session): Member? {
        val name = holderName?.trim().orEmpty()
        if (name.isEmpty()) return null
        val parts = name.split(" ", limit = 2)
        return Member(id = "seed", firstName = parts.getOrNull(0), lastName = parts.getOrNull(1))
    }

    override suspend fun loadCard(session: Session) = Card(
        id = cardServiceId.toString(),
        holderName = holderName,
        displayNumber = cardDisplayNumber,
        status = CardStatus.ACTIVE,
        planName = planName,
    )

    override suspend fun loadCredential(session: Session): CheckInCredential =
        CheckInCredential.Multisport(
            symbology = Symbology.QR,
            cardServiceId = cardServiceId,
            installationId = installationId,
            countryCode = countryCode,
            countryWindId = countryWindId,
        )

    override suspend fun loadUsage(session: Session): UsageSummary? = null

    override suspend fun loadVisits(session: Session, page: Int, pageSize: Int): List<Visit> = emptyList()
}
