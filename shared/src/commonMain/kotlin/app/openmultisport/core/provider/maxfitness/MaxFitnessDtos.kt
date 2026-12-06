package app.openmultisport.core.provider.maxfitness

import kotlinx.serialization.json.JsonNull
import app.openmultisport.core.model.Place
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
     * The credit kept with the service, from `wallet.total_deposit`, or null
     * when the profile has no wallet. The service's own app shows it as
     * "Your credit".
     */
    val credit: Double? = profile?.let { obj ->
        ((obj["wallet"] as? JsonObject)?.get("total_deposit") as? JsonPrimitive)?.content?.toDoubleOrNull()
    }

    /**
     * The member's current gym pass, from `season_tickets`, or null when
     * there is none.
     *
     * A GUESS at the shape, to be replaced once a real paid pass has been
     * seen: every captured profile so far had the field empty. It takes the
     * first entry of the list (or of the object, if passes are keyed by id),
     * looks for a name under the names such a field usually has - on the
     * entry itself or on a `season_ticket` / `product` / `article` inside it
     * - and for an end date likewise. A pass it cannot name is still a pass:
     * [Pass.name] is then null and the app says only that there is one.
     */
    val pass: Pass? = profile?.let { obj ->
        val entry = when (val tickets = obj["season_tickets"]) {
            is JsonArray -> tickets.firstOrNull() as? JsonObject
            is JsonObject -> tickets.values.firstOrNull { it is JsonObject } as? JsonObject
                ?: tickets.takeIf { it.isNotEmpty() && it.values.any { value -> value is JsonPrimitive } }
            else -> null
        } ?: return@let null
        val places = listOf(entry) + PASS_INSIDE.mapNotNull { entry[it] as? JsonObject }
        Pass(
            name = places.firstNotNullOfOrNull { text(it, *PASS_NAME) },
            validUntilMillis = places.firstNotNullOfOrNull { place ->
                PASS_END.firstNotNullOfOrNull { key -> text(place, key)?.let(::dateMillis) }
            },
        )
    }

    /** A gym pass, as far as the profile could be read - see [pass]. */
    class Pass(val name: String?, val validUntilMillis: Long?)

    /**
     * The profile's key names, with no values: what an error can say about a
     * shape it did not understand without repeating anything personal.
     */
    val shape: String = describe(root, depth = 0)

    private companion object {
        val WRAPPERS = listOf("data", "member", "user", "result")
        val ID_KEYS = listOf("id", "member_id", "memberId")
        val PHOTO_KEYS = listOf("image", "custom_image")

        val PASS_INSIDE = listOf("season_ticket", "product", "article", "tariff")
        val PASS_NAME = arrayOf("name", "title", "season_ticket_name", "product_name", "article_name", "tariff_name", "label")
        val PASS_END = listOf("valid_to", "valid_until", "date_to", "to", "until", "end_date", "ends_at", "expires_at", "expiration", "expiration_date")

        private val DATE = Regex("^(\\d{4})-(\\d{2})-(\\d{2})(?:[T ](\\d{2}):(\\d{2})(?::(\\d{2}))?)?")

        /**
         * `2026-12-31` or `2026-12-31 23:59:59` as epoch milliseconds, read as
         * UTC: the service's dates carry no zone, and a pass's last day is
         * shown as a date, where a few hours either way do not show. A date
         * with no time means the end of that day.
         */
        fun dateMillis(value: String): Long? {
            val match = DATE.find(value.trim()) ?: return null
            val (y, m, d) = match.destructured.toList().take(3).map { it.toInt() }
            if (m !in 1..12 || d !in 1..31) return null
            val hasTime = match.groupValues[4].isNotEmpty()
            val seconds = if (hasTime) {
                match.groupValues[4].toInt() * 3600L + match.groupValues[5].toInt() * 60L + (match.groupValues[6].toIntOrNull() ?: 0)
            } else 86_399L
            // Days since 1970-01-01 for a civil date (Howard Hinnant's algorithm).
            val yy = if (m <= 2) y - 1 else y
            val era = (if (yy >= 0) yy else yy - 399) / 400
            val yoe = yy - era * 400
            val doy = (153 * (m + (if (m > 2) -3 else 9)) + 2) / 5 + d - 1
            val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
            val days = era * 146_097L + doe - 719_468L
            return (days * 86_400L + seconds) * 1000L
        }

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

/**
 * The gym list, read leniently like the profile: an object keyed by gym id
 * (as seen), or a plain list. Only what a map shows is taken.
 */
internal object MaxFitnessBranches {
    fun places(root: JsonElement, providerId: String): List<Place> {
        val items: List<JsonObject> = when (root) {
            is JsonObject -> root.values.filterIsInstance<JsonObject>()
            is JsonArray -> root.filterIsInstance<JsonObject>()
            else -> emptyList()
        }
        return items.mapNotNull { obj ->
            val id = text(obj, "id") ?: return@mapNotNull null
            Place(
                id = id,
                providerId = providerId,
                name = text(obj, "app_name", "name"),
                street = text(obj, "street"),
                city = text(obj, "city"),
                zip = text(obj, "zip"),
                phone = text(obj, "contact_phone"),
                note = null,
            )
        }.sortedBy { it.name.orEmpty() }
    }

    private fun text(obj: JsonObject, vararg keys: String): String? = keys.firstNotNullOfOrNull { key ->
        (obj[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content?.trim()?.ifBlank { null }
    }
}
