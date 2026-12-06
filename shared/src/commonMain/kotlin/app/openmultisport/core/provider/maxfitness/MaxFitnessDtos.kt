package app.openmultisport.core.provider.maxfitness

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive

/** `POST /member/auth` request body. */
@Serializable
internal data class MaxFitnessAuthRequest(
    val email: String,
    val password: String,
)

/**
 * `POST /member/auth` response. The app reads `response.data.token`, so the
 * bearer is the top-level `token` field. Other fields are ignored.
 */
@Serializable
internal data class MaxFitnessAuthResponse(
    val token: String? = null,
)

/**
 * `GET /member/me`. Only the `id` is required - it is the `memberId` the QR
 * encodes. The id arrives as a JSON number, so it is read as a [JsonElement]
 * and its primitive content kept verbatim (no quotes), which is what
 * [MaxFitnessQr] re-emits. The name fields are optional nice-to-haves for the
 * card face and are matched leniently across the shapes the profile may use.
 */
@Serializable
internal data class MaxFitnessMemberDto(
    val id: JsonElement? = null,
    val firstName: String? = null,
    val lastName: String? = null,
    val name: String? = null,
    @SerialName("first_name") val firstNameSnake: String? = null,
    @SerialName("last_name") val lastNameSnake: String? = null,
    val email: String? = null,
) {
    /** The id as the bare token the server sent (e.g. `123456`), or null. */
    val idContent: String? get() = (id as? JsonPrimitive)?.content?.takeIf { it.isNotBlank() && it != "null" }

    val first: String? get() = firstName ?: firstNameSnake
    val last: String? get() = lastName ?: lastNameSnake

    /** A display name from whatever the profile carries, or null. */
    val holderName: String?
        get() = name?.takeIf { it.isNotBlank() }
            ?: listOfNotNull(first, last).joinToString(" ").ifBlank { null }
}
