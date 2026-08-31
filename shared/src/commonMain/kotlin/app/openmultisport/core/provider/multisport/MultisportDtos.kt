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
)
