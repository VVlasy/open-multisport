package app.openmultisport.core.provider.multisport

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonNames
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull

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
    // The wire is camelCase (the app's PascalCase C# names are not what ships).
    val cardImagePath: String? = null,
    // No server-side face photo exists (the photo is device-local); stays null.
    val userPhotoUrl: String? = null,
    val loyaltyProgramEnabled: Boolean? = null,
    val cardTypeCode: String? = null,
    val isVirtualOnly: Boolean? = null,
    val clientStatus: String? = null,
    val euzAccountId: Int? = null,
    // The registered push token, reused when writing notification consents.
    val deviceToken: String? = null,
    val notificationMarketingConsent: Boolean? = null,
    val notificationSystemConsent: Boolean? = null,
)

/**
 * `POST /api/v2/{c}/{l}/Notification/GetFailedVisitError`.
 *
 * Answers `204` with no body when there is nothing to say, which is nearly
 * always; this is the shape of the rest, from the app's
 * `FailedVisitErrorResponse`. A body has never been captured, so both casings
 * are accepted: the wire has been camelCase everywhere else, the C# is
 * PascalCase, and a guess that is wrong here shows up as an empty dialog.
 */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
internal data class FailedVisitErrorDto(
    @JsonNames("Title") val title: String? = null,
    @JsonNames("Content") val content: String? = null,
    @JsonNames("RegistrationStatus") val registrationStatus: String? = null,
)

/** `GET /api/v1/{c}/{l}/Card/GetUserPhotoVerificationStatus`. */
@Serializable
internal data class PhotoVerificationStatusDto(
    /**
     * Number or name, like the other status responses - it arrives as
     * `"Unverified"` but nothing promises that, and `String?` only worked here
     * because `isLenient` coerces a bare number. Read through `statusText`.
     */
    val status: JsonElement? = null,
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
    /**
     * A null *value*, not an absent field.
     *
     * The official app sends `"marketingConsent": null` to mean "leave the
     * stored consent alone", and the server needs the key: omitting it is a
     * 500. This client's `Json` has `explicitNulls = false`, so a Kotlin
     * `Boolean?` of null would be dropped from the body entirely - hence
     * `JsonNull`, which is a value and survives.
     */
    val marketingConsent: JsonElement = JsonNull,
    val systemConsent: JsonElement = JsonNull,
    val mobileAppLanguage: String = "en",
)

// ── Photo change ────────────────────────────────────────────────────────

/** `GET /api/v1/{c}/{l}/Register/CheckIfPhotoChangeLimitHasBeenExceeded`. */
@Serializable
internal data class CheckPhotoChangeLimitDto(
    val status: String? = null,
)

/** `POST /api/v1/{c}/{l}/Register/SubmitPhotoChange`. */
@Serializable
internal data class SubmitPhotoChangeRequestDto(
    val phoneInstallationId: String,
)

@Serializable
internal data class SubmitPhotoChangeResponseDto(
    val status: String? = null,
)

// ── Device registration (v1, read-only) ────────────────────────────────

/** `POST /api/v1/{c}/{l}/Register/CheckMatchingLastDeviceRegistration`. */
@Serializable
internal data class CheckMatchingDeviceRequestDto(
    val phoneInstallationId: String? = null,
    val phoneBrand: String = "Apple",
    val phoneModel: String = "iPhone",
    val phoneName: String = "OpenMultisport",
    val osVersion: String = "18.0",
)

@Serializable
internal data class CheckMatchingDeviceResponseDto(
    val hasActiveRegistrations: Boolean? = null,
    val isMatching: Boolean? = null,
)

/** `POST /api/v1/{c}/{l}/Register/GetCurrentPhoneInstallationForUser`. */
@Serializable
internal data class CurrentPhoneInstallationResponseDto(
    val installationId: String? = null,
)

/** `POST /api/v1/{c}/{l}/Register/IsSmsCodeViaEmailAllowed`. */
@Serializable
internal data class SmsViaEmailAllowedResponseDto(
    val allowed: Boolean? = null,
)

// ── Card setup: SMS registration + AssignVirtualAccess (MUTATING) ────────
// Enum-valued responses: the server may emit the status as a number (1 = OK) or
// as a name, so `status` is a JsonElement and MultisportProvider maps both.

@Serializable
internal data class GetSmsVerificationCodeRequestDto(
    val phoneNumber: String,
    val privacyPolicyAgreementAccepted: Boolean? = true,
    val marketingContentAgreementAccepted: Boolean? = false,
    val phoneName: String = "OpenMultisport",
    val osVersionNumber: String = "18.0",
    val phoneBrand: String = "Apple",
    val phoneModel: String = "iPhone",
)

@Serializable
internal data class ConfirmSmsVerificationCodeRequestDto(
    val phoneNumber: String,
    val verificationCode: Int,
    val phoneInstallationId: String,
    val proceedWhenPhoneNumberAssignedToDifferentAccount: Boolean = false,
    val phoneName: String = "OpenMultisport",
    val osVersionNumber: String = "18.0",
    val phoneBrand: String = "Apple",
    val phoneModel: String = "iPhone",
)

@Serializable
internal data class AssignVirtualAccessRequestDto(
    val phoneInstallationId: String,
)

/** Shared shape for the enum-status responses above. */
@Serializable
internal data class StatusResponseDto(
    val status: JsonElement? = null,
)

/** `POST Facility/cluster` - the map feed: every partner place, as a pin. */
@Serializable
internal data class FacilityClusterDto(
    val locations: List<FacilityLocationDto> = emptyList(),
)

@Serializable
internal data class FacilityLocationDto(
    val facilityId: String? = null,
    val latitude: Double? = null,
    val longitude: Double? = null,
    val publicationStatus: String? = null,
)

/** `GET Facility/{id}` (v2) - one place in full. Only what a map's sheet shows is read. */
@Serializable
internal data class FacilityDetailsDto(
    val facilityId: String? = null,
    val name: String? = null,
    val note: String? = null,
    val address: String? = null,
    val zip: String? = null,
    val city: String? = null,
    val phone: String? = null,
    val www: String? = null,
    val logoPath: String? = null,
    val latitude: Double? = null,
    val longitude: Double? = null,
)
