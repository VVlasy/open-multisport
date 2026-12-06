package app.openmultisport.core.provider.maxfitness

import app.openmultisport.core.model.Place
import app.openmultisport.core.Clock
import app.openmultisport.core.SystemClock
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.model.UsageSummary
import app.openmultisport.core.model.Visit
import app.openmultisport.core.net.ApiClient
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.provider.ProviderCapabilities
import app.openmultisport.core.provider.ProviderException
import app.openmultisport.core.provider.ProviderNotSupportedException
import app.openmultisport.core.provider.ProviderProtocolException
import app.openmultisport.core.provider.SignInRequest
import app.openmultisport.core.provider.SportsProvider
import app.openmultisport.core.runCatchingCancellable
import kotlinx.serialization.json.JsonElement

/**
 * Client for the My Max Fitness backend (Membex, `api.membex.cz`), written
 * against docs/MAXFITNESS.md.
 *
 * It is the simplest kind of account provider: sign in for a bearer, read the
 * member id once, and the check-in QR is generated on the device from that id
 * and the clock - see [MaxFitnessQr] and [CheckInCredential.MaxFitness]. So,
 * like MultiSport, the code renders offline and the watch mirrors it; unlike
 * MultiSport there is no device binding, SMS setup, photo, history or usage,
 * because the app has none for this card.
 */
class MaxFitnessProvider(
    private val endpoints: MaxFitnessEndpoints = MaxFitnessEndpoints.CZ,
    private val api: ApiClient = ApiClient(endpoints.baseUrl, endpoints.userAgent, endpoints.staticHeaders),
    private val clock: Clock = SystemClock,
) : SportsProvider {

    override val id: String = "maxfitness"
    override val displayName: String = "Max Fitness"

    override val capabilities = ProviderCapabilities(
        // The QR is built on the device, so it renders with no network.
        offlineCode = true,
        // The app exposes neither a visit history nor a usage/limit screen for
        // this card.
        visitHistory = false,
        usageSummary = false,
        // No refresh token; an expired bearer means signing in again from the
        // stored credentials, which the client keeps for exactly this.
        sessionRefresh = false,
    )

    private var cachedToken: String? = null
    private var cachedMember: MaxFitnessMemberDto? = null

    private fun requireConfigured() {
        if (!endpoints.isConfigured) {
            throw ProviderNotSupportedException("Max Fitness endpoint is not configured.")
        }
    }

    override suspend fun signIn(request: SignInRequest): Session {
        requireConfigured()
        val response = try {
            api.postJson<MaxFitnessAuthRequest, MaxFitnessAuthResponse>(
                path = endpoints.authPath,
                body = MaxFitnessAuthRequest(email = request.identifier, password = request.secret),
            )
        } catch (failure: ProviderException) {
            throw when (failure.reason) {
                FailureReason.AUTH_REQUIRED -> ProviderAuthException("That email or password wasn't accepted.")
                FailureReason.RATE_LIMITED ->
                    ProviderException(FailureReason.RATE_LIMITED, "Too many attempts. Wait a moment and try again.")
                FailureReason.SERVER ->
                    ProviderException(FailureReason.SERVER, "The provider's server had a problem. Try again shortly.")
                else -> failure
            }
        }
        val token = response.token
            ?: throw ProviderProtocolException("auth response carried no token")
        // The token endpoint returns no expiry; a null expiry means "until the
        // server says 401", which the client handles by replaying the login.
        return Session(accessToken = token, refreshToken = null, expiresAtMillis = null)
    }

    override suspend fun refreshSession(session: Session): Session {
        // No refresh token is issued; re-authentication needs the credentials,
        // which the provider does not keep (the client replays them).
        throw ProviderAuthException("session expired - sign in again")
    }

    override suspend fun loadMember(session: Session): Member? {
        val dto = member(session)
        val id = dto.idContent ?: return null
        return Member(id = id, firstName = dto.first, lastName = dto.last)
    }

    override suspend fun loadCard(session: Session): Card {
        val dto = member(session)
        val id = dto.idContent
        return Card(
            id = id ?: "card",
            holderName = dto.holderName,
            displayNumber = id,
            // Only a member the service has banned shows as suspended. Its
            // `active` flag is about a paid membership, not about entry - see
            // MaxFitnessMemberDto.banned.
            status = if (dto.banned == true) CardStatus.SUSPENDED else CardStatus.ACTIVE,
            photoUrl = dto.photoUrl(endpoints.baseUrl),
            // The pass is a guess at the profile's shape - see
            // MaxFitnessMemberDto.pass. A pass with no readable name still
            // shows as one, under the service's own name.
            planName = dto.pass?.let { it.name ?: PASS_WITHOUT_NAME },
            validUntilMillis = dto.pass?.validUntilMillis,
            credit = dto.credit,
            creditCurrency = if (dto.credit != null) "CZK" else null,
        )
    }

    /** The profile carries the picture inline; it is read from the same answer the card is. */
    override suspend fun loadMemberPhoto(session: Session): String? = member(session).photoBase64

    override suspend fun isMemberPhotoAwaitingApproval(session: Session): Boolean = member(session).photoAwaitingApproval

    override suspend fun loadCredential(session: Session): CheckInCredential {
        val profile = member(session)
        // The keys alone, never the values: enough to see what shape arrived.
        val id = profile.idContent
            ?: throw ProviderProtocolException("member profile carried no id - it has ${profile.shape}")
        return CheckInCredential.MaxFitness(symbology = Symbology.QR, memberId = id)
    }

    /**
     * `GET /v1/time` → plain-text Unix **seconds**. Best-effort: the QR falls
     * back to the device clock, which is the offline case it is built for.
     */
    /**
     * The chain's gyms. The list has each one's name and street address but
     * no coordinates, so the places come without them and the app finds
     * those on the device. One call has everything; [loadPlace] reads the
     * same list.
     */
    override suspend fun loadPlaces(): List<Place> {
        val root = api.getJson<JsonElement>(endpoints.branchesPath)
        return MaxFitnessBranches.places(root, providerId = id)
    }

    override suspend fun loadPlace(id: String): Place? = loadPlaces().firstOrNull { it.id == id }

    override suspend fun serverTimeMillis(): Long? {
        if (!endpoints.isConfigured) return null
        return runCatchingCancellable {
            val text = api.getText(endpoints.timePath)
            text.trim().toLongOrNull()?.takeIf { it > 0 }?.let { it * 1000 }
        }.getOrNull()
    }

    override suspend fun loadUsage(session: Session): UsageSummary? = null

    override suspend fun loadVisits(session: Session, page: Int, pageSize: Int): List<Visit> = emptyList()

    override suspend fun signOut(session: Session) {
        cachedToken = null
        cachedMember = null
    }

    private companion object {
        /** What a pass is called when the profile's name for it could not be read. */
        const val PASS_WITHOUT_NAME = "Gym pass"
    }

    private suspend fun member(session: Session): MaxFitnessMemberDto {
        requireConfigured()
        cachedMember?.let { if (cachedToken == session.accessToken) return it }
        val dto = MaxFitnessMemberDto(api.getJson<JsonElement>(endpoints.mePath, session.accessToken))
        cachedToken = session.accessToken
        cachedMember = dto
        return dto
    }
}
