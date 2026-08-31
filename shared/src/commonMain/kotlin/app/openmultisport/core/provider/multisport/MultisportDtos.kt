package app.openmultisport.core.provider.multisport

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Wire types.
 *
 * Every field here is a hypothesis until the capture confirms it, which is why
 * the client is configured with `ignoreUnknownKeys = true` and why almost
 * everything is nullable: a wrong guess should degrade a screen, not crash the
 * app. Rename the fields (or add `@SerialName`) to match what you observe.
 */

@Serializable
internal data class LoginRequestDto(
    val email: String,
    val password: String,
    val deviceId: String? = null,
)

@Serializable
internal data class TokenResponseDto(
    @SerialName("access_token") val accessToken: String? = null,
    val accessTokenCamel: String? = null,
    @SerialName("refresh_token") val refreshToken: String? = null,
    @SerialName("expires_in") val expiresInSeconds: Long? = null,
    val tokenType: String? = null,
) {
    /** Tolerates both snake_case and camelCase until the capture settles it. */
    val token: String? get() = accessToken ?: accessTokenCamel
}

@Serializable
internal data class ProfileDto(
    val id: String? = null,
    val firstName: String? = null,
    val lastName: String? = null,
)

@Serializable
internal data class CardDto(
    val id: String? = null,
    val number: String? = null,
    val maskedNumber: String? = null,
    val status: String? = null,
    val planName: String? = null,
    val validUntil: String? = null,
    val validUntilMillis: Long? = null,
)

@Serializable
internal data class CheckInCodeDto(
    val code: String? = null,
    val value: String? = null,
    /** e.g. "QR", "CODE_128", "PDF_417" - map in [toSymbology]. */
    val symbology: String? = null,
    val format: String? = null,
    val validForSeconds: Int? = null,
    val expiresInSeconds: Int? = null,
    val serverTimeMillis: Long? = null,
    /** Present only if the server hands out a seed the client derives from. */
    val secret: String? = null,
    val periodSeconds: Int? = null,
    val digits: Int? = null,
) {
    val payload: String? get() = code ?: value
    val validity: Int? get() = validForSeconds ?: expiresInSeconds
    val symbologyName: String? get() = symbology ?: format
}

@Serializable
internal data class VisitDto(
    val id: String? = null,
    val facilityName: String? = null,
    val clubName: String? = null,
    val city: String? = null,
    val enteredAt: String? = null,
    val enteredAtMillis: Long? = null,
    val serviceName: String? = null,
    val status: String? = null,
) {
    val name: String? get() = facilityName ?: clubName
}

@Serializable
internal data class VisitsPageDto(
    val items: List<VisitDto> = emptyList(),
    val content: List<VisitDto> = emptyList(),
    val totalPages: Int? = null,
) {
    val visits: List<VisitDto> get() = items.ifEmpty { content }
}

@Serializable
internal data class UsageDto(
    val used: Int? = null,
    val visitsUsed: Int? = null,
    val limit: Int? = null,
    val visitsAllowed: Int? = null,
    val periodStartMillis: Long? = null,
    val periodEndMillis: Long? = null,
) {
    val usedCount: Int get() = used ?: visitsUsed ?: 0
    val allowed: Int? get() = limit ?: visitsAllowed
}
