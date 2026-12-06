package app.openmultisport.core.provider.maxfitness

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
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
 * `GET .../member/me`, read leniently.
 *
 * Only the id is required - it is the `memberId` the QR encodes - and the
 * profile's exact shape was not in the handoff, so it is looked for wherever a
 * profile commonly puts it: at the top level, or one or two objects down under
 * `data`, `member`, `user` or `result`, as `id`, `member_id` or `memberId`.
 * The id usually arrives as a JSON number; its primitive content is kept
 * verbatim (no quotes), which is what [MaxFitnessQr] re-emits. The name fields
 * are optional nice-to-haves for the card face.
 */
internal class MaxFitnessMemberDto(root: JsonElement) {

    /** The profile object itself: the first place an id is found. */
    private val profile: JsonObject? = candidates(root).firstOrNull { idOf(it) != null }

    /** The id as the bare token the server sent (e.g. `123456`), or null. */
    val idContent: String? = profile?.let(::idOf)

    val first: String? = profile?.let { text(it, "first_name", "firstName", "firstname", "name_first") }
    val last: String? = profile?.let { text(it, "last_name", "lastName", "lastname", "surname", "name_last") }

    /** A display name from whatever the profile carries, or null. */
    val holderName: String? =
        listOfNotNull(first, last).joinToString(" ").ifBlank { null }
            ?: profile?.let { text(it, "name", "full_name", "fullName", "display_name") }

    /**
     * Where the member's photo is, when the profile gives a link to it: the
     * approved `image` first, then the member's own `custom_image`. A full
     * link is taken as it is and a path is read against [baseUrl]; anything
     * else - no photo, or the picture itself inlined - gives null, and the
     * card shows initials instead.
     */
    fun photoUrl(baseUrl: String): String? = profile?.let { obj ->
        listOf("image", "custom_image").firstNotNullOfOrNull { key ->
            val value = text(obj, key)?.trim() ?: return@firstNotNullOfOrNull null
            when {
                value.startsWith("https://") || value.startsWith("http://") -> value
                value.startsWith("/") && !value.startsWith("//") && ' ' !in value -> baseUrl.trimEnd('/') + value
                else -> null
            }
        }
    }

    /**
     * Whether the membership is usable, as far as the profile says: `banned`
     * set means no, `active` cleared means no, and a profile that carries
     * neither says nothing (null). The service writes both as 0 or 1.
     */
    val usable: Boolean? = profile?.let { obj ->
        val banned = flag(obj, "banned")
        val active = flag(obj, "active")
        when {
            banned == true || active == false -> false
            banned == null && active == null -> null
            else -> true
        }
    }

    /**
     * The profile's key names, with no values: what an error can say about a
     * shape it did not understand without repeating anything personal.
     */
    val shape: String = describe(root, depth = 0)

    private companion object {
        val WRAPPERS = listOf("data", "member", "user", "result")
        val ID_KEYS = listOf("id", "member_id", "memberId")

        /** The root, then each wrapper under it, then each wrapper under those. */
        fun candidates(root: JsonElement): List<JsonObject> {
            val top = root as? JsonObject ?: return emptyList()
            val second = WRAPPERS.mapNotNull { top[it] as? JsonObject }
            val third = second.flatMap { inner -> WRAPPERS.mapNotNull { inner[it] as? JsonObject } }
            return listOf(top) + second + third
        }

        fun idOf(obj: JsonObject): String? = ID_KEYS.firstNotNullOfOrNull { key ->
            (obj[key] as? JsonPrimitive)?.content?.takeIf { it.isNotBlank() && it != "null" }
        }

        /** A yes/no the service writes as 0/1 (or as a boolean), or null when it is absent. */
        fun flag(obj: JsonObject, key: String): Boolean? = when ((obj[key] as? JsonPrimitive)?.content) {
            "1", "true" -> true
            "0", "false" -> false
            else -> null
        }

        fun text(obj: JsonObject, vararg keys: String): String? = keys.firstNotNullOfOrNull { key ->
            (obj[key] as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf { it.isNotBlank() }
        }

        fun describe(element: JsonElement, depth: Int): String = when (element) {
            is JsonObject -> element.entries.joinToString(", ", "{", "}") { (key, value) ->
                if (value is JsonObject && depth < 2) "$key: ${describe(value, depth + 1)}" else key
            }
            is JsonArray -> "[${element.size} items]"
            else -> "a bare value"
        }
    }
}
