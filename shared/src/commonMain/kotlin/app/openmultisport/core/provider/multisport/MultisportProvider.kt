package app.openmultisport.core.provider.multisport

import app.openmultisport.core.Clock
import app.openmultisport.core.SystemClock
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.Notification
import app.openmultisport.core.model.NotificationConsents
import app.openmultisport.core.model.NotificationIcon
import app.openmultisport.core.model.NotificationStatus
import app.openmultisport.core.model.AssignAccessResult
import app.openmultisport.core.model.DeviceInfo
import app.openmultisport.core.model.DeviceInstallationInfo
import app.openmultisport.core.model.DeviceRegistrationInfo
import app.openmultisport.core.model.SmsCodeResult
import app.openmultisport.core.model.SmsConfirmResult
import app.openmultisport.core.model.PhotoChangeLimitStatus
import app.openmultisport.core.model.PhotoChangeResult
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.model.UsageSummary
import app.openmultisport.core.model.Visit
import app.openmultisport.core.net.ApiClient
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.provider.ProviderException
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.model.WatchVerificationRequest
import app.openmultisport.core.model.WatchSignInRequest
import app.openmultisport.core.model.StoredCredentials
import app.openmultisport.core.provider.ProviderCapabilities
import app.openmultisport.core.provider.ProviderNotSupportedException
import app.openmultisport.core.provider.ProviderProtocolException
import app.openmultisport.core.provider.SignInRequest
import app.openmultisport.core.provider.SportsProvider
import app.openmultisport.core.runCatchingCancellable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive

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
        val response = try {
            api.postForm<TokenResponseDto>(
                path = endpoints.tokenPath,
                form = mapOf(
                    "client_id" to endpoints.clientId,
                    "grant_type" to "password",
                    "username" to request.identifier,
                    "password" to request.secret,
                    "country_code" to endpoints.country,
                ),
            )
        } catch (failure: ProviderException) {
            throw signInFailure(failure)
        }
        val token = response.accessToken
            ?: throw ProviderProtocolException("token response carried no access_token")
        return Session(
            accessToken = token,
            refreshToken = null,
            expiresAtMillis = response.expiresInSeconds?.let { clock.nowMillis() + it * 1000 },
            extras = buildMap { request.deviceId?.let { put("deviceId", it) } },
        )
    }

    /**
     * Turns the token endpoint's OAuth error body into a sentence.
     *
     * The failure arrives carrying the raw response - `unexpected status 400
     * {"error":"invalid_request", ...}` - which is the right thing to keep in a
     * log and the wrong thing to show a member who mistyped a password. The
     * OAuth `error` code is the part with meaning; the rest is a URL to
     * OpenIddict's documentation.
     */
    private fun signInFailure(failure: ProviderException): ProviderException =
        translateSignInFailure(failure)

    internal companion object Errors {
        /** The `"error": "…"` field of an OAuth error body. */
        private val OAUTH_ERROR = Regex("\"error\"\\s*:\\s*\"([a-z_]+)\"")

        internal fun translateSignInFailure(failure: ProviderException): ProviderException {
            val code = OAUTH_ERROR.find(failure.message ?: "")?.groupValues?.getOrNull(1)
            return when {
                // `invalid_client` is what this server answers with for a bad
                // password, whatever the name suggests.
                code == "invalid_grant" || code == "invalid_client" ->
                    ProviderAuthException("That email or password wasn't accepted.")

                code == "invalid_request" ->
                    ProviderAuthException("Enter your email and password.")

                failure.reason == FailureReason.RATE_LIMITED ->
                    ProviderException(FailureReason.RATE_LIMITED, "Too many attempts. Wait a moment and try again.")

                failure.reason == FailureReason.SERVER ->
                    ProviderException(FailureReason.SERVER, "MultiSport's server had a problem. Try again shortly.")

                else -> failure
            }
        }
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
            status = when (val raw = dto.cardStatus?.trim()) {
                null -> CardStatus.UNKNOWN
                "1", "Active" -> CardStatus.ACTIVE
                "2", "Inactive" -> CardStatus.EXPIRED
                else -> when (raw.uppercase()) {
                    "ACTIVE" -> CardStatus.ACTIVE
                    "INACTIVE", "EXPIRED", "DEACTIVATED" -> CardStatus.EXPIRED
                    "SUSPENDED", "BLOCKED", "ONHOLD" -> CardStatus.SUSPENDED
                    else -> CardStatus.UNKNOWN
                }
            },
            planName = dto.cardProductName,
            imageUrl = dto.cardImagePath,
            photoUrl = dto.userPhotoUrl,
            activatedAtMillis = dto.activationDate?.let { Iso8601.parseUtcMillis(it) },
            validUntilMillis = dto.deactivationDate?.let { Iso8601.parseUtcMillis(it) },
            loyaltyEnabled = dto.loyaltyProgramEnabled,
            productCode = dto.cardTypeCode,
            isVirtualOnly = dto.isVirtualOnly,
        )
    }

    override suspend fun loadCredential(session: Session): CheckInCredential {
        val dto = cardDetails(session)
        val cardServiceId = dto.cardServiceId
            ?: throw ProviderProtocolException("card details carried no cardServiceId")
        // No registered virtual-access device means the card is not set up: the
        // member skipped setup, or it was never activated. That is a normal
        // state to render ("set up your card"), not a protocol error.
        val installationId = dto.currentVAPhoneInstallationId ?: return CheckInCredential.None
        val countryCode = dto.euzAccountTenantCountryCode ?: endpoints.country
        return CheckInCredential.Multisport(
            symbology = Symbology.QR,
            cardServiceId = cardServiceId,
            installationId = installationId,
            countryCode = countryCode,
            countryWindId = MsCountries.windId(countryCode),
        )
    }

    override suspend fun loadPhotoVerificationStatus(session: Session): PhotoVerificationStatus? {
        requireConfigured()
        val installationId = cardDetails(session).currentVAPhoneInstallationId ?: return null
        val dto = api.getJson<PhotoVerificationStatusDto>(
            endpoints.photoVerificationStatusPath(installationId),
            session.accessToken,
        )
        // Zero-based, unlike its neighbours: `UserPhotoVerificationStatus` is
        // declared with no explicit values, while `CardStatus` in the same
        // namespace starts at Active = 1 and the photo-change statuses start at
        // OK = 1. The mismatch three lines below is not a bug.
        return when (statusText(dto.status)) {
            null -> null
            "0", "Unverified" -> PhotoVerificationStatus.UNVERIFIED
            "1", "Verified" -> PhotoVerificationStatus.VERIFIED
            "2", "Rejected" -> PhotoVerificationStatus.REJECTED
            "3", "Reverification" -> PhotoVerificationStatus.REVERIFICATION
            else -> PhotoVerificationStatus.UNKNOWN
        }
    }

    // ── Failed visits ──────────────────────────────────────────────
    /**
     * `POST Notification/GetFailedVisitError` with an empty form body, the way
     * the official app's `ScanCardViewModel.FailedVisitCallLoop` sends it
     * every three seconds while the code is on screen. `204` is the normal
     * answer; a body means a reader turned the member away and says why.
     */
    override suspend fun checkFailedVisit(session: Session): FailedVisit? {
        requireConfigured()
        val dto = api.postFormOrNull<FailedVisitErrorDto>(
            path = endpoints.failedVisitErrorPath(),
            form = emptyMap(),
            token = session.accessToken,
        ) ?: return null
        val title = dto.title?.trim().orEmpty()
        val content = dto.content?.trim().orEmpty()
        // A 200 with nothing in it is still nothing to show.
        if (title.isEmpty() && content.isEmpty()) return null
        return FailedVisit(title = title, content = content, registrationStatus = dto.registrationStatus)
    }

    // ── Photo change ───────────────────────────────────────────────

    override suspend fun checkPhotoChangeLimit(session: Session): PhotoChangeLimitStatus {
        requireConfigured()
        val dto = api.getJson<CheckPhotoChangeLimitDto>(
            endpoints.checkPhotoChangeLimitPath(),
            session.accessToken,
        )
        return when (val raw = dto.status?.trim()) {
            "1", "OK" -> PhotoChangeLimitStatus.OK
            "2", "LimitExceeded" -> PhotoChangeLimitStatus.LIMIT_EXCEEDED
            "999", "TemporaryProblemTryAgainLater" -> PhotoChangeLimitStatus.TEMPORARY_PROBLEM
            else -> PhotoChangeLimitStatus.UNKNOWN
        }
    }

    override suspend fun submitPhotoChange(session: Session, installationId: String?): PhotoChangeResult {
        requireConfigured()
        val target = installationId
            ?: cardDetails(session).currentVAPhoneInstallationId
            ?: throw ProviderProtocolException("card details carried no currentVAPhoneInstallationId")
        val dto = api.postJson<SubmitPhotoChangeRequestDto, SubmitPhotoChangeResponseDto>(
            path = endpoints.submitPhotoChangePath(),
            body = SubmitPhotoChangeRequestDto(phoneInstallationId = target),
            token = session.accessToken,
        )
        return when (val raw = dto.status?.trim()) {
            "1", "OK" -> PhotoChangeResult.OK
            "2", "LimitExceeded" -> PhotoChangeResult.LIMIT_EXCEEDED
            "3", "InvalidRequest" -> PhotoChangeResult.INVALID_REQUEST
            "999", "TemporaryProblemTryAgainLater" -> PhotoChangeResult.TEMPORARY_PROBLEM
            else -> PhotoChangeResult.UNKNOWN
        }
    }

    // ── Device registration (read-only) ────────────────────────────

    override suspend fun checkMatchingDevice(
        session: Session,
        installationId: String?,
        deviceInfo: DeviceInfo,
    ): DeviceRegistrationInfo? {
        requireConfigured()
        val target = installationId ?: cardDetails(session).currentVAPhoneInstallationId
        val dto = api.postJson<CheckMatchingDeviceRequestDto, CheckMatchingDeviceResponseDto>(
            path = endpoints.checkMatchingDevicePath(),
            body = CheckMatchingDeviceRequestDto(
                phoneInstallationId = target,
                phoneBrand = deviceInfo.phoneBrand,
                phoneModel = deviceInfo.phoneModel,
                phoneName = deviceInfo.phoneName,
                osVersion = majorVersion(deviceInfo.osVersionNumber),
            ),
            token = session.accessToken,
        )
        return DeviceRegistrationInfo(
            hasActiveRegistrations = dto.hasActiveRegistrations ?: false,
            isMatching = dto.isMatching ?: false,
        )
    }

    override suspend fun currentInstallation(session: Session): DeviceInstallationInfo? {
        requireConfigured()
        val dto = api.postJson<Map<String, String>, CurrentPhoneInstallationResponseDto>(
            path = endpoints.currentInstallationPath(),
            body = emptyMap(),
            token = session.accessToken,
        )
        return DeviceInstallationInfo(installationId = dto.installationId)
    }

    // ── Card setup (MUTATING): SMS registration + AssignVirtualAccess ────
    // The status field can arrive as a number (1 = OK) or a name; statusText
    // normalises it and each when() accepts both forms.

    override suspend fun requestSmsCode(
        session: Session,
        phoneNumber: String,
        privacyAccepted: Boolean,
        marketingAccepted: Boolean,
        deviceInfo: DeviceInfo,
    ): SmsCodeResult {
        requireConfigured()
        val dto = api.postJson<GetSmsVerificationCodeRequestDto, StatusResponseDto>(
            path = endpoints.smsVerificationCodePath(),
            body = GetSmsVerificationCodeRequestDto(
                phoneNumber = normalisePhoneNumber(phoneNumber, endpoints.diallingCode),
                privacyPolicyAgreementAccepted = privacyAccepted,
                marketingContentAgreementAccepted = marketingAccepted,
                phoneName = deviceInfo.phoneName,
                osVersionNumber = majorVersion(deviceInfo.osVersionNumber),
                phoneBrand = deviceInfo.phoneBrand,
                phoneModel = deviceInfo.phoneModel,
            ),
            token = session.accessToken,
        )
        return when (statusText(dto.status)) {
            "1", "OK" -> SmsCodeResult.OK
            "2", "DeviceAssignmentLimitExceeded" -> SmsCodeResult.DEVICE_LIMIT_EXCEEDED
            "3", "InvalidPhoneNumber" -> SmsCodeResult.INVALID_PHONE
            "4", "TemporaryProblemTryAgainLater" -> SmsCodeResult.TEMPORARY_PROBLEM
            "5", "UserSmsLimitExceeded" -> SmsCodeResult.USER_SMS_LIMIT
            else -> SmsCodeResult.UNKNOWN
        }
    }

    override suspend fun confirmSmsCode(
        session: Session,
        phoneNumber: String,
        code: Int,
        installationId: String,
        deviceInfo: DeviceInfo,
    ): SmsConfirmResult {
        requireConfigured()
        val dto = api.postJson<ConfirmSmsVerificationCodeRequestDto, StatusResponseDto>(
            path = endpoints.confirmSmsVerificationCodePath(),
            body = ConfirmSmsVerificationCodeRequestDto(
                phoneNumber = normalisePhoneNumber(phoneNumber, endpoints.diallingCode),
                verificationCode = code,
                phoneInstallationId = installationId,
                phoneName = deviceInfo.phoneName,
                osVersionNumber = majorVersion(deviceInfo.osVersionNumber),
                phoneBrand = deviceInfo.phoneBrand,
                phoneModel = deviceInfo.phoneModel,
            ),
            token = session.accessToken,
        )
        return when (statusText(dto.status)) {
            "1", "OK" -> SmsConfirmResult.OK
            "2", "DeviceAssignmentLimitExceeded" -> SmsConfirmResult.DEVICE_LIMIT_EXCEEDED
            "3", "InvalidVerificationCode" -> SmsConfirmResult.INVALID_CODE
            "4", "InvalidPhoneNumber" -> SmsConfirmResult.INVALID_PHONE
            "5", "InvalidPhoneInstallationId" -> SmsConfirmResult.INVALID_INSTALLATION
            "6", "PhoneNumberAssignedToDifferentAccount" -> SmsConfirmResult.PHONE_ON_OTHER_ACCOUNT
            "7", "TemporaryProblemTryAgainLater" -> SmsConfirmResult.TEMPORARY_PROBLEM
            // Carrying the server's own word rather than collapsing to
            // UNKNOWN. A code can only be confirmed once, so an unreadable
            // reply spends it - and being told "unknown" leaves nothing to act
            // on and nothing to map next time.
            else -> throw ProviderProtocolException(
                "unexpected confirm status: ${statusText(dto.status) ?: "none"}",
            )
        }
    }

    override suspend fun assignVirtualAccess(session: Session, installationId: String): AssignAccessResult {
        requireConfigured()
        val dto = api.postJson<AssignVirtualAccessRequestDto, StatusResponseDto>(
            path = endpoints.assignVirtualAccessPath(),
            body = AssignVirtualAccessRequestDto(phoneInstallationId = installationId),
            token = session.accessToken,
        )
        // Card details now report a different registered device; drop the cache.
        cachedDetails = null
        cachedToken = null
        return when (statusText(dto.status)) {
            "1", "OK" -> AssignAccessResult.OK
            "2", "InvalidParameters" -> AssignAccessResult.INVALID_PARAMETERS
            "3", "InstallationNotActive" -> AssignAccessResult.INSTALLATION_NOT_ACTIVE
            "999", "TemporaryProblemTryAgainLater" -> AssignAccessResult.TEMPORARY_PROBLEM
            else -> AssignAccessResult.UNKNOWN
        }
    }

    /** The enum status as a token, whether the server sent a number or a name. */
    private fun statusText(element: JsonElement?): String? = (element as? JsonPrimitive)?.content

    override suspend fun isSmsViaEmailAllowed(session: Session): Boolean? {
        requireConfigured()
        val dto = api.postJson<Map<String, String>, SmsViaEmailAllowedResponseDto>(
            path = endpoints.smsViaEmailAllowedPath(),
            body = emptyMap(),
            token = session.accessToken,
        )
        return dto.allowed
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
    // ── Notifications ────────────────────────────────────────────────

    override suspend fun loadNotifications(session: Session, days: Int): List<Notification> {
        requireConfigured()
        val dtos = api.postJson<GetPushNotificationListRequestDto, List<NotificationDto>>(
            path = endpoints.pushNotificationListPath(),
            body = GetPushNotificationListRequestDto(noOfDays = days),
            token = session.accessToken,
        )
        return dtos.mapNotNull { dto ->
            val id = dto.pushNotificationId ?: return@mapNotNull null
            Notification(
                id = id,
                title = dto.title ?: return@mapNotNull null,
                content = dto.content,
                link = dto.link,
                campaignLabel = dto.campaignLabel,
                scheduledDate = dto.scheduledDate,
                icon = toNotificationIcon(dto.icon),
                status = toNotificationStatus(dto.status),
            )
        }
    }

    override suspend fun unseenNotificationCount(session: Session): Int {
        requireConfigured()
        val dto = api.postJson<Map<String, String>, UnseenNotificationCountDto>(
            path = endpoints.unseenCountPath(),
            body = emptyMap(),
            token = session.accessToken,
        )
        return dto.count ?: 0
    }

    override suspend fun markNotificationsRead(session: Session, ids: List<Int>) {
        if (ids.isEmpty()) return
        requireConfigured()
        api.postJson<NotificationStatusUpdateRequestDto, Unit>(
            path = endpoints.updateNotificationStatusPath(),
            body = NotificationStatusUpdateRequestDto(pushNotificationId = ids),
            token = session.accessToken,
        )
    }

    override suspend fun loadNotificationConsents(session: Session): NotificationConsents? {
        requireConfigured()
        val dto = cardDetails(session)
        val marketing = dto.notificationMarketingConsent ?: return null
        val system = dto.notificationSystemConsent ?: return null
        return NotificationConsents(marketing = marketing, system = system)
    }

    override suspend fun setNotificationConsents(session: Session, marketing: Boolean?, system: Boolean?) {
        requireConfigured()
        val details = cardDetails(session)
        val accountId = details.euzAccountId
            ?: throw ProviderProtocolException("card details carried no euzAccountId")
        api.postJson<UpsertNotificationConsentsRequestDto, Map<String, String>>(
            path = endpoints.upsertConsentsPath(),
            body = UpsertNotificationConsentsRequestDto(
                endUserAccountId = accountId,
                // Bind the consent to the *registered* push token (the same
                // 142-char value the official app sends), not the "*******"
                // placeholder - otherwise the server records it against nothing
                // and the change never sticks. The push itself still reaches the
                // registered device, not this clone.
                deviceToken = details.deviceToken ?: "*******",
                marketingConsent = marketing?.let { JsonPrimitive(it) } ?: JsonNull,
                systemConsent = system?.let { JsonPrimitive(it) } ?: JsonNull,
                mobileAppLanguage = endpoints.lang,
            ),
            token = session.accessToken,
        )
        // Invalidate cached card details so the next read fetches fresh consent values.
        cachedDetails = null
        cachedToken = null
    }

    private fun toNotificationIcon(raw: String?): NotificationIcon = when (raw?.trim()) {
        "1", "Benefit" -> NotificationIcon.BENEFIT
        "2", "Discount" -> NotificationIcon.DISCOUNT
        "3", "Pin" -> NotificationIcon.PIN
        "4", "Card" -> NotificationIcon.CARD
        "5", "Star" -> NotificationIcon.STAR
        else -> NotificationIcon.UNKNOWN
    }

    private fun toNotificationStatus(raw: String?): NotificationStatus = when (raw?.trim()) {
        "0", "Unseen" -> NotificationStatus.UNSEEN
        "1", "Seen" -> NotificationStatus.SEEN
        "2", "Read" -> NotificationStatus.READ
        else -> NotificationStatus.UNKNOWN
    }

    override suspend fun serverTimeMillis(): Long? {
        if (!endpoints.isConfigured) return null
        return runCatchingCancellable {
            val iso = api.postJson<Map<String, String>, String>(endpoints.utcNowPath, emptyMap())
            Iso8601.parseUtcMillis(iso)
        }.getOrNull()
    }

    /**
     * The card-details call, written down for a watch to make: the same URL
     * and headers [cardDetails] sends, token included, and the field the
     * id is read from in [GetUserCardDetailsDto].
     */
    override fun watchVerification(session: Session): WatchVerificationRequest? {
        requireConfigured()
        return WatchVerificationRequest(
            url = api.baseUrl + endpoints.cardDetailsPath(),
            headers = buildMap {
                put("User-Agent", api.userAgent)
                put("Accept", "application/json")
                putAll(api.staticHeaders)
                put("Authorization", "Bearer ${session.accessToken}")
            },
            installationIdField = "currentVAPhoneInstallationId",
        )
    }

    /**
     * The token call, written down for a watch to make: the same form
     * [signIn] posts, with the member's credentials, and the fields of the
     * answer that carry the token and its lifetime.
     */
    override fun watchSignIn(credentials: StoredCredentials): WatchSignInRequest? {
        requireConfigured()
        return WatchSignInRequest(
            url = api.baseUrl + endpoints.tokenPath,
            headers = buildMap {
                put("User-Agent", api.userAgent)
                put("Accept", "application/json")
                put("Content-Type", "application/x-www-form-urlencoded")
                putAll(api.staticHeaders)
            },
            form = mapOf(
                "client_id" to endpoints.clientId,
                "grant_type" to "password",
                "username" to credentials.identifier,
                "password" to credentials.secret,
                "country_code" to endpoints.country,
            ),
            tokenField = "access_token",
            expiresField = "expires_in",
        )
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
