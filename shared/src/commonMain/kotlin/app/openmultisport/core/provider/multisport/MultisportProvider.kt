package app.openmultisport.core.provider.multisport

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
import app.openmultisport.core.net.ApiClient
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.provider.ProviderCapabilities
import app.openmultisport.core.provider.ProviderNotSupportedException
import app.openmultisport.core.provider.ProviderProtocolException
import app.openmultisport.core.provider.SignInRequest
import app.openmultisport.core.provider.SportsProvider
import app.openmultisport.core.runCatchingCancellable

/**
 * Client for the MultiSport mobile API (`api-mobile.bsinternational.pl`),
 * written against docs/API-NOTES.md.
 *
 * Two things make this provider unusual, both established by the capture:
 *
 *  - **The check-in code is generated on the device, not fetched.** Sign-in and
 *    one card-details call supply everything [VisitCode] needs; the credential
 *    is [CheckInCredential.Multisport] and the watch produces codes offline.
 *  - **There is no visit history or usage endpoint.** The official app exposes
 *    neither, so [loadVisits] and [loadUsage] are empty and the capabilities
 *    say so, rather than inventing screens the backend cannot fill.
 */
class MultisportProvider(
    private val endpoints: MultisportEndpoints = MultisportEndpoints.CZ,
    private val api: ApiClient = ApiClient(endpoints.baseUrl, endpoints.userAgent, endpoints.staticHeaders),
    private val clock: Clock = SystemClock,
) : SportsProvider {

    override val id: String = "multisport"
    override val displayName: String = "MultiSport"

    override val capabilities = ProviderCapabilities(
        // Confirmed: the code renders in Airplane Mode (docs/API-NOTES.md).
        offlineCode = true,
        // The app exposes neither history nor a usage/limit screen.
        visitHistory = false,
        usageSummary = false,
        // No refresh token is issued; an expired session means signing in again.
        sessionRefresh = false,
    )

    // GetUserCardDetails supplies the member, the card and the credential, so
    // one call is cached per access token instead of fetching it three times.
    private var cachedToken: String? = null
    private var cachedDetails: GetUserCardDetailsDto? = null

    private fun requireConfigured() {
        if (!endpoints.isConfigured) {
            throw ProviderNotSupportedException("MultiSport endpoints are not configured.")
        }
    }

    override suspend fun signIn(request: SignInRequest): Session {
        requireConfigured()
        val response = api.postForm<TokenResponseDto>(
            path = endpoints.tokenPath,
            form = mapOf(
                "client_id" to endpoints.clientId,
                "grant_type" to "password",
                "username" to request.identifier,
                "password" to request.secret,
                "country_code" to endpoints.country,
            ),
        )
        val token = response.accessToken
            ?: throw ProviderProtocolException("token response carried no access_token")
        return Session(
            accessToken = token,
            refreshToken = null,
            expiresAtMillis = response.expiresInSeconds?.let { clock.nowMillis() + it * 1000 },
            extras = buildMap { request.deviceId?.let { put("deviceId", it) } },
        )
    }

    override suspend fun refreshSession(session: Session): Session {
        // The password grant returns no refresh token; re-authentication needs
        // the credentials, which the provider does not keep.
        throw ProviderAuthException("session expired - sign in again")
    }

    override suspend fun loadMember(session: Session): Member? {
        val dto = cardDetails(session)
        val first = dto.firstName
        val last = dto.lastName
        if (first == null && last == null) return null
        return Member(id = dto.cardServiceId?.toString() ?: "member", firstName = first, lastName = last)
    }

    override suspend fun loadCard(session: Session): Card {
        val dto = cardDetails(session)
        return Card(
            id = dto.cardServiceId?.toString() ?: "card",
            holderName = listOfNotNull(dto.firstName, dto.lastName).joinToString(" ").ifBlank { null },
            displayNumber = dto.cardNumber?.toString(),
            status = when (dto.cardStatus?.uppercase()) {
                "ACTIVE" -> CardStatus.ACTIVE
                "SUSPENDED", "BLOCKED", "ONHOLD" -> CardStatus.SUSPENDED
                "EXPIRED", "INACTIVE", "DEACTIVATED" -> CardStatus.EXPIRED
                else -> CardStatus.UNKNOWN
            },
            planName = dto.cardProductName,
        )
    }

    override suspend fun loadCredential(session: Session): CheckInCredential {
        val dto = cardDetails(session)
        val cardServiceId = dto.cardServiceId
            ?: throw ProviderProtocolException("card details carried no cardServiceId")
        val installationId = dto.currentVAPhoneInstallationId
            ?: throw ProviderProtocolException("card details carried no currentVAPhoneInstallationId")
        val countryCode = dto.euzAccountTenantCountryCode ?: endpoints.country
        return CheckInCredential.Multisport(
            symbology = Symbology.QR,
            cardServiceId = cardServiceId,
            installationId = installationId,
            countryCode = countryCode,
            countryWindId = MsCountries.windId(countryCode),
        )
    }

    override suspend fun loadUsage(session: Session): UsageSummary? = null

    override suspend fun loadVisits(session: Session, page: Int, pageSize: Int): List<Visit> = emptyList()

    override suspend fun signOut(session: Session) {
        cachedToken = null
        cachedDetails = null
        if (!endpoints.isConfigured) return
        runCatchingCancellable { api.postEmpty(endpoints.logoutPath, session.accessToken) }
    }

    /**
     * `POST /UtcNow` (unauthenticated, empty JSON body) returns the server's
     * time as an ISO-8601 string. The app calls this to anchor the check-in
     * code's clock; we do the same, falling back to the device clock on any
     * failure.
     */
    override suspend fun serverTimeMillis(): Long? {
        if (!endpoints.isConfigured) return null
        return runCatchingCancellable {
            val iso = api.postJson<Map<String, String>, String>(endpoints.utcNowPath, emptyMap())
            Iso8601.parseUtcMillis(iso)
        }.getOrNull()
    }

    private suspend fun cardDetails(session: Session): GetUserCardDetailsDto {
        requireConfigured()
        cachedDetails?.let { if (cachedToken == session.accessToken) return it }
        val dto = api.getJson<GetUserCardDetailsDto>(endpoints.cardDetailsPath(), session.accessToken)
        cachedToken = session.accessToken
        cachedDetails = dto
        return dto
    }
}
