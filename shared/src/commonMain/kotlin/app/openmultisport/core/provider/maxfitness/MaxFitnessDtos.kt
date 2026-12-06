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
     * link is taken as it is and a short path is read against [baseUrl].
     *
     * This service sends the picture itself in those fields, not a link -
     * see [photoBase64] - and an encoded JPEG begins with a slash, so
     * anything long is not a path.
     */
    fun photoUrl(baseUrl: String): String? = profile?.let { obj ->
        PHOTO_KEYS.firstNotNullOfOrNull { key ->
            val value = text(obj, key)?.trim() ?: return@firstNotNullOfOrNull null
            when {
                value.length > MAX_LINK -> null
                value.startsWith("https://") || value.startsWith("http://") -> value
                value.startsWith("/") && !value.startsWith("//") && ' ' !in value && '.' in value -> baseUrl.trimEnd('/') + value
                else -> null
            }
        }
    }

    /**
     * True when the member has sent a new photo that the service's staff
     * have not ruled on yet: `custom_image` is there and `custom_image_state`
     * is neither an approval nor a refusal. The service's own app shows that
     * photo, marked as awaiting approval, rather than the approved one.
     *
     * The state's exact words were never captured, only that there is one,
     * so anything that is not clearly settled counts as waiting.
     */
    val photoAwaitingApproval: Boolean = profile?.let { obj ->
        val state = text(obj, "custom_image_state")?.trim()?.lowercase().orEmpty()
        inline(obj, "custom_image") != null && SETTLED.none { state.startsWith(it) }
    } ?: false

    /**
     * The member's photo itself, base64-encoded, when the profile carries it
     * inline: the one awaiting approval if there is one (see
     * [photoAwaitingApproval]), else the approved `image`, else the member's
     * own `custom_image`. Recognised by how an encoded JPEG or PNG begins; a
     * `data:` prefix is dropped. Null when there is none.
     */
    val photoBase64: String? = profile?.let { obj ->
        val order = if (photoAwaitingApproval) PHOTO_KEYS.reversed() else PHOTO_KEYS
        order.firstNotNullOfOrNull { inline(obj, it) }
    }

    /**
     * Whether the service has barred the member: `banned` set (it writes 0
     * or 1). Null when the profile does not say.
     *
     * `active` is deliberately not read as the card's state. A member with
     * no paid membership has `active: 0` and still enters on this code -
     * with a partner card shown after it - so "inactive" is not "cannot
     * enter", and calling such a card suspended was wrong.
     */
    val banned: Boolean? = profile?.let { flag(it, "banned") }

    /**
     * The profile's key names, with no values: what an error can say about a
     * shape it did not understand without repeating anything personal.
     */
    val shape: String = describe(root, depth = 0)

    private companion object {
        val WRAPPERS = listOf("data", "member", "user", "result")
        val ID_KEYS = listOf("id", "member_id", "memberId")
        val PHOTO_KEYS = listOf("image", "custom_image")

        /** How a photo state that staff have ruled on begins, either way. */
        val SETTLED = listOf("approv", "accept", "confirm", "valid", "verif", "reject", "declin", "denied", "refus")

        /** The picture a field carries inline, or null when it holds none. */
        fun inline(obj: JsonObject, key: String): String? =
            text(obj, key)?.trim()?.substringAfter("base64,")
                ?.takeIf { it.length > MAX_LINK && (it.startsWith("/9j/") || it.startsWith("iVBOR")) }

        /** Longer than any link or path; shorter than any picture. */
        const val MAX_LINK = 2048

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
