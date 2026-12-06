package app.openmultisport.core.provider.demo

import app.openmultisport.core.model.Place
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
 * The demo backend for a Max Fitness card: shaped like
 * [app.openmultisport.core.provider.maxfitness.MaxFitnessProvider], not like
 * MultiSport.
 *
 * Any email signs in; the member gets a fixed id, and the code is the real
 * Max Fitness token built from it on the device - the same AES path the live
 * card takes, so the phone, the watches and a Garmin all draw it exactly as
 * they would a real one. No device binding, SMS setup, photo, history or
 * usage, because Max Fitness has none.
 */
class DemoMaxFitnessProvider(
    private val clock: Clock = SystemClock,
) : SportsProvider {

    override val id: String = "maxfitness-demo"
    override val displayName: String = "Max Fitness (demo)"

    override val capabilities = ProviderCapabilities(
        offlineCode = true,
        visitHistory = false,
        usageSummary = false,
        sessionRefresh = true,
    )

    override suspend fun signIn(request: SignInRequest): Session {
        if (request.identifier.isBlank()) throw ProviderAuthException("Enter any email to sign in to the demo")
        return Session(
            accessToken = "maxfitness-demo-token",
            refreshToken = "maxfitness-demo-refresh",
            expiresAtMillis = clock.nowMillis() + 3_600_000,
        )
    }

    override suspend fun refreshSession(session: Session): Session =
        session.copy(expiresAtMillis = clock.nowMillis() + 3_600_000)

    override suspend fun loadMember(session: Session) = Member(id = MEMBER_ID, firstName = "Kristýna", lastName = "Nováková")

    override suspend fun loadCard(session: Session) = Card(
        id = MEMBER_ID,
        holderName = "Kristýna Nováková",
        displayNumber = MEMBER_ID,
        status = CardStatus.ACTIVE,
    )

    override suspend fun loadCredential(session: Session): CheckInCredential =
        CheckInCredential.MaxFitness(symbology = Symbology.QR, memberId = MEMBER_ID)

    override suspend fun loadUsage(session: Session): UsageSummary? = null

    override suspend fun loadVisits(session: Session, page: Int, pageSize: Int): List<Visit> = emptyList()

    /** Made-up gyms the way the real list gives them: addresses, no coordinates. */
    override suspend fun loadPlaces(): List<Place> = listOf(
        Place("mf-demo-1", id, "Max Fitness Demo Centrum", "Na Poříčí 1068", "Praha", "110 00"),
        Place("mf-demo-2", id, "Max Fitness Demo Flora", "Vinohradská 2828/151", "Praha", "130 00"),
        Place("mf-demo-3", id, "Max Fitness Demo Plzeň", "Gerská 34", "Plzeň", "323 00"),
    )

    override suspend fun loadPlace(id: String): Place? = loadPlaces().firstOrNull { it.id == id }

    companion object {
        /** The demo member's id: what the QR encodes. */
        const val MEMBER_ID: String = "123456"
    }
}
