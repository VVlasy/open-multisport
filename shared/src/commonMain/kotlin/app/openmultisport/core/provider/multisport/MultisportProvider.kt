package app.openmultisport.core.provider.multisport

import app.openmultisport.core.Clock
import app.openmultisport.core.SystemClock
import app.openmultisport.core.runCatchingCancellable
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
import app.openmultisport.core.net.ApiClient
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.provider.ProviderCapabilities
import app.openmultisport.core.provider.ProviderNotSupportedException
import app.openmultisport.core.provider.ProviderProtocolException
import app.openmultisport.core.provider.SignInRequest
import app.openmultisport.core.provider.SportsProvider

/**
 * Client for the MultiSport mobile API.
 *
 * The API is undocumented, so this is written against the shape recorded in
 * docs/API-NOTES.md and reconstructed by the capture tooling. The structure -
 * request, DTO, mapping - is complete and compiles; what the capture supplies
 * is the endpoint paths in [MultisportEndpoints] and any field renames in
 * `MultisportDtos.kt`.
 *
 * Points marked `TODO(sniff)` are the specific decisions the capture settles.
 */
class MultisportProvider(
    private val endpoints: MultisportEndpoints = MultisportEndpoints.NOT_YET_CAPTURED,
    private val api: ApiClient = ApiClient(endpoints.baseUrl, endpoints.userAgent, endpoints.staticHeaders),
    private val clock: Clock = SystemClock,
) : SportsProvider {

    override val id: String = "multisport"
    override val displayName: String = "MultiSport"

    /**
     * TODO(sniff): set `offlineCode` from capture step 5 (Airplane Mode).
     * It is false here because a server-issued code is the conservative
     * assumption; if the code turns out to be derivable, flip it and the watch
     * gains full standalone operation with no other change.
     */
    override val capabilities = ProviderCapabilities(
        offlineCode = false,
        visitHistory = true,
        usageSummary = true,
        sessionRefresh = true,
    )

    private fun requireConfigured() {
        if (!endpoints.isConfigured) {
            throw ProviderNotSupportedException(
                "MultiSport endpoints are not configured yet. Capture the API " +
                    "(docs/SNIFFING.md), then fill in MultisportEndpoints.",
            )
        }
    }

    override suspend fun signIn(request: SignInRequest): Session {
        requireConfigured()
        // TODO(sniff): confirm the request body. Some APIs use form encoding or
        // an OAuth password grant rather than a JSON body.
        val response = api.postJson<LoginRequestDto, TokenResponseDto>(
            path = endpoints.login,
            body = LoginRequestDto(
                email = request.identifier,
                password = request.secret,
                deviceId = request.deviceId,
            ),
        )
        val token = response.token
            ?: throw ProviderProtocolException("login response carried no access token")
        return Session(
            accessToken = token,
            refreshToken = response.refreshToken,
            expiresAtMillis = response.expiresInSeconds?.let { clock.nowMillis() + it * 1000 },
            extras = buildMap { request.deviceId?.let { put("deviceId", it) } },
        )
    }

    override suspend fun refreshSession(session: Session): Session {
        requireConfigured()
        val refreshToken = session.refreshToken
            ?: throw ProviderAuthException("no refresh token - sign in again")
        // TODO(sniff): confirm whether refresh takes the refresh token in the
        // body, as a bearer header, or as a cookie.
        val response = api.postJson<Map<String, String>, TokenResponseDto>(
            path = endpoints.refresh,
            body = mapOf("refresh_token" to refreshToken),
        )
        val token = response.token ?: throw ProviderAuthException("refresh did not return a token")
        return session.copy(
            accessToken = token,
            refreshToken = response.refreshToken ?: refreshToken,
            expiresAtMillis = response.expiresInSeconds?.let { clock.nowMillis() + it * 1000 },
        )
    }

    override suspend fun loadMember(session: Session): Member? {
        requireConfigured()
        val dto = api.getJson<ProfileDto>(endpoints.profile, session.accessToken)
        return Member(
            id = dto.id ?: return null,
            firstName = dto.firstName,
            lastName = dto.lastName,
        )
    }

    override suspend fun loadCard(session: Session): Card {
        requireConfigured()
        val dto = api.getJson<CardDto>(endpoints.card, session.accessToken)
        return Card(
            id = dto.id ?: "card",
            displayNumber = dto.maskedNumber ?: dto.number?.let { mask(it) },
            status = when (dto.status?.uppercase()) {
                "ACTIVE", "OK", "VALID" -> CardStatus.ACTIVE
                "SUSPENDED", "BLOCKED", "ON_HOLD" -> CardStatus.SUSPENDED
                "EXPIRED", "INACTIVE" -> CardStatus.EXPIRED
                else -> CardStatus.UNKNOWN
            },
            planName = dto.planName,
            validUntilMillis = dto.validUntilMillis,
        )
    }

    override suspend fun loadCredential(session: Session): CheckInCredential {
        requireConfigured()
        val dto = api.getJson<CheckInCodeDto>(endpoints.checkInCode, session.accessToken)
        val symbology = toSymbology(dto.symbologyName)

        // Best case: the server hands out a seed and the client derives codes.
        // That is what makes the watch work with the phone out of range.
        val secret = dto.secret
        if (secret != null) {
            return CheckInCredential.Rotating(
                symbology = symbology,
                secretBase32 = secret,
                periodSeconds = dto.periodSeconds ?: 30,
                digits = dto.digits ?: 6,
                // TODO(sniff): confirm the algorithm; SHA-1 is the TOTP default.
                algorithm = HmacAlgorithm.SHA1,
            )
        }

        val payload = dto.payload
            ?: throw ProviderProtocolException("check-in response carried no code")

        // TODO(sniff): if the capture shows the same payload every time and it
        // still scans hours later, this is really a Static credential - return
        // CheckInCredential.Static and the watch stops needing the phone.
        val validity = dto.validity
        return if (validity != null) {
            CheckInCredential.Issued(
                symbology = symbology,
                payload = payload,
                issuedAtMillis = dto.serverTimeMillis ?: clock.nowMillis(),
                validForSeconds = validity,
            )
        } else {
            CheckInCredential.Static(symbology = symbology, payload = payload)
        }
    }

    override suspend fun loadUsage(session: Session): UsageSummary {
        requireConfigured()
        val dto = api.getJson<UsageDto>(endpoints.usage, session.accessToken)
        return UsageSummary(
            periodStartMillis = dto.periodStartMillis,
            periodEndMillis = dto.periodEndMillis,
            visitsUsed = dto.usedCount,
            visitsAllowed = dto.allowed,
        )
    }

    override suspend fun loadVisits(session: Session, page: Int, pageSize: Int): List<Visit> {
        requireConfigured()
        val dto = api.getJson<VisitsPageDto>(
            path = endpoints.visits,
            token = session.accessToken,
            query = mapOf(
                endpoints.pageParameter to page.toString(),
                endpoints.pageSizeParameter to pageSize.toString(),
            ),
        )
        return dto.visits.mapIndexed { index, visit ->
            Visit(
                id = visit.id ?: "visit-$page-$index",
                facilityName = visit.name ?: "Unknown facility",
                facilityCity = visit.city,
                // TODO(sniff): the capture will show whether timestamps are epoch
                // millis or ISO-8601 strings; parse accordingly.
                enteredAtMillis = visit.enteredAtMillis ?: 0L,
                serviceName = visit.serviceName,
                status = when (visit.status?.uppercase()) {
                    "ACCEPTED", "OK", "SUCCESS" -> VisitStatus.ACCEPTED
                    "REJECTED", "DENIED", "ERROR" -> VisitStatus.REJECTED
                    "PENDING" -> VisitStatus.PENDING
                    else -> VisitStatus.UNKNOWN
                },
            )
        }
    }

    override suspend fun signOut(session: Session) {
        if (!endpoints.isConfigured) return
        runCatchingCancellable { api.postEmpty(endpoints.logout, session.accessToken) }
    }

    private fun mask(number: String): String =
        if (number.length <= 4) number else "•••• " + number.takeLast(4)

    internal fun toSymbology(name: String?): Symbology = when (name?.uppercase()?.replace("-", "_")) {
        "QR", "QR_CODE", "QRCODE" -> Symbology.QR
        "CODE_128", "CODE128", "C128" -> Symbology.CODE_128
        "PDF_417", "PDF417" -> Symbology.PDF_417
        "AZTEC" -> Symbology.AZTEC
        "EAN_13", "EAN13" -> Symbology.EAN_13
        "DATA_MATRIX", "DATAMATRIX" -> Symbology.DATA_MATRIX
        // TODO(sniff): confirm the default. QR is the safe guess because it
        // carries the most data, but a turnstile reader is often Code 128.
        else -> Symbology.QR
    }
}
