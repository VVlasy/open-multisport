package app.openmultisport.core.provider.multisport

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Wire types for the MultiSport API, matched to captured responses
 * (docs/API-NOTES.md). Everything is nullable and unknown keys are ignored, so
 * a backend change degrades a screen rather than crashing the app.
 */

/** `POST /connect/token` response (OAuth2 password grant; no refresh token). */
@Serializable
internal data class TokenResponseDto(
    @SerialName("access_token") val accessToken: String? = null,
    @SerialName("expires_in") val expiresInSeconds: Long? = null,
    @SerialName("token_type") val tokenType: String? = null,
    val scope: String? = null,
)

/**
 * `GET /api/v1/{country}/{lang}/Card/GetUserCardDetails`.
 *
 * The fields the check-in code needs are [cardServiceId],
 * [currentVAPhoneInstallationId] and [euzAccountTenantCountryCode]; the rest
 * populate the card screen. Property names match the JSON keys as observed.
 */
@Serializable
internal data class GetUserCardDetailsDto(
    val cardServiceId: Int? = null,
    val firstName: String? = null,
    val lastName: String? = null,
    val cardNumber: Long? = null,
    val offlineCode: String? = null,
    val cardStatus: String? = null,
    val currentVAPhoneInstallationId: String? = null,
    val euzAccountTenantCountryCode: String? = null,
    val cardProductName: String? = null,
    val activationDate: String? = null,
    val deactivationDate: String? = null,
    @SerialName("CardImagePath") val cardImagePath: String? = null,
    @SerialName("UserPhotoUrl") val userPhotoUrl: String? = null,
    @SerialName("LoyaltyProgramEnabled") val loyaltyProgramEnabled: Boolean? = null,
    @SerialName("CardTypeCode") val cardTypeCode: String? = null,
    @SerialName("IsVirtualOnly") val isVirtualOnly: Boolean? = null,
    @SerialName("ClientStatus") val clientStatus: String? = null,
    val euzAccountId: Int? = null,
    val notificationMarketingConsent: Boolean? = null,
    val notificationSystemConsent: Boolean? = null,
)

/** `GET /api/v1/{c}/{l}/Card/GetUserPhotoVerificationStatus`. */
@Serializable
internal data class PhotoVerificationStatusDto(
    @SerialName("Status") val status: String? = null,
)

// ── Notifications (v2) ──────────────────────────────────────────────────

@Serializable
internal data class GetPushNotificationListRequestDto(
    val noOfDays: Int = 30,
)

@Serializable
internal data class NotificationDto(
    val pushNotificationId: Int? = null,
    val title: String? = null,
    val content: String? = null,
    val link: String? = null,
    val campaignLabel: String? = null,
    val scheduledDate: String? = null,
    val icon: String? = null,
    val status: String? = null,
)

@Serializable
internal data class UnseenNotificationCountDto(
    val count: Int? = null,
)

@Serializable
internal data class NotificationStatusUpdateRequestDto(
    val pushNotificationId: List<Int>,
    val status: String = "Read",
)

@Serializable
internal data class UpsertNotificationConsentsRequestDto(
    val endUserAccountId: Int,
    val deviceToken: String = "*******",
    val marketingConsent: Boolean,
    val systemConsent: Boolean,
    val mobileAppLanguage: String = "en",
)

// ── Photo change ────────────────────────────────────────────────────────

/** `GET /api/v1/{c}/{l}/Register/CheckIfPhotoChangeLimitHasBeenExceeded`. */
@Serializable
internal data class CheckPhotoChangeLimitDto(
    @SerialName("Status") val status: String? = null,
)

/** `POST /api/v1/{c}/{l}/Register/SubmitPhotoChange`. */
@Serializable
internal data class SubmitPhotoChangeRequestDto(
    @SerialName("PhoneInstallationId") val phoneInstallationId: String,
)

@Serializable
internal data class SubmitPhotoChangeResponseDto(
    @SerialName("Status") val status: String? = null,
)

// ── Device registration (v1, read-only) ────────────────────────────────

/** `POST /api/v1/{c}/{l}/Register/CheckMatchingLastDeviceRegistration`. */
@Serializable
internal data class CheckMatchingDeviceRequestDto(
    @SerialName("PhoneInstallationId") val phoneInstallationId: String? = null,
    @SerialName("PhoneBrand") val phoneBrand: String = "Apple",
    @SerialName("PhoneModel") val phoneModel: String = "iPhone",
    @SerialName("PhoneName") val phoneName: String = "OpenMultisport",
    @SerialName("OsVersion") val osVersion: String = "18.0",
)

@Serializable
internal data class CheckMatchingDeviceResponseDto(
    @SerialName("HasActiveRegistrations") val hasActiveRegistrations: Boolean? = null,
    @SerialName("IsMatching") val isMatching: Boolean? = null,
)

/** `POST /api/v1/{c}/{l}/Register/GetCurrentPhoneInstallationForUser`. */
@Serializable
internal data class CurrentPhoneInstallationResponseDto(
    @SerialName("InstallationId") val installationId: String? = null,
)

/** `POST /api/v1/{c}/{l}/Register/IsSmsCodeViaEmailAllowed`. */
@Serializable
internal data class SmsViaEmailAllowedResponseDto(
    @SerialName("Allowed") val allowed: Boolean? = null,
)
