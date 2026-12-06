package app.openmultisport.core.debug

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlin.concurrent.Volatile

/**
 * The shape of a JSON value: its field names and the kind of each value, and
 * nothing of the values themselves.
 *
 * This is what a debug report can say about a server's answer without
 * repeating a name, an email, a card number or a token: `{id: number,
 * first_name: text(3), branch: {id: number, name: text(4)}}`. A string says
 * what kind of text it is and how long - a link (and the host it points at),
 * a path, a date, digits, an email, encoded data, or just text - and never
 * what it says. A number says only that it is a number, except 0 and 1,
 * which are how these services write no and yes; true, false and null are
 * given as they are. None of that identifies anybody.
 */
object JsonShape {

    private const val MAX_DEPTH = 6

    fun of(element: JsonElement): String = describe(element, 0)

    /** The shape of [text] if it is JSON, else what kind of body it was. */
    fun ofText(text: String): String {
        if (text.isBlank()) return "an empty body"
        // Only an object or a list counts: the parser would take a bare word,
        // an error page's first tag included, for a JSON literal.
        val first = text.trimStart().first()
        val parsed = if (first == '{' || first == '[') runCatching { Json.parseToJsonElement(text) }.getOrNull() else null
        return parsed?.let(::of) ?: "not JSON (${text.length} characters)"
    }

    private val link = Regex("^https?://([^/?#:]+)", RegexOption.IGNORE_CASE)
    private val date = Regex("^\\d{4}-\\d{2}-\\d{2}([T ]\\d{2}:\\d{2}.*)?$")
    private val encoded = Regex("^[A-Za-z0-9+/_=-]+$")

    /** What kind of text [value] is, and how long - see the class comment. */
    internal fun kindOf(value: String): String {
        val text = value.trim()
        val host = link.find(text)?.groupValues?.get(1)
        return when {
            text.isEmpty() -> "text(empty)"
            host != null -> "link to $host"
            text.startsWith("data:") -> "data(${text.length})"
            date.matches(text) -> if (text.length > 10) "date and time" else "date"
            text.all { it.isDigit() } -> "digits(${text.length})"
            '@' in text && ' ' !in text -> "email"
            // Before paths: an encoded JPEG begins with a slash too.
            text.startsWith("/9j/") && text.length >= 64 -> "encoded jpeg(${text.length})"
            text.startsWith("iVBOR") && text.length >= 64 -> "encoded png(${text.length})"
            text.length >= 64 && encoded.matches(text) -> "encoded(${text.length})"
            text.startsWith("/") || (('/' in text) && ' ' !in text && '.' in text.substringAfterLast('/')) -> "path(${text.length})"
            else -> "text(${text.length})"
        }
    }

    private fun describe(element: JsonElement, depth: Int): String = when (element) {
        is JsonNull -> "null"
        is JsonPrimitive -> when {
            element.isString -> kindOf(element.content)
            element.content == "true" || element.content == "false" -> element.content
            element.content == "0" || element.content == "1" -> element.content
            else -> "number"
        }
        is JsonObject ->
            if (depth >= MAX_DEPTH) "{…}"
            else element.entries.joinToString(", ", "{", "}") { (key, value) -> "$key: ${describe(value, depth + 1)}" }
        is JsonArray -> when {
            element.isEmpty() -> "[]"
            depth >= MAX_DEPTH -> "[…]"
            // The first item stands for the rest: lists here are of one kind.
            else -> "[${element.size} × ${describe(element.first(), depth + 1)}]"
        }
    }
}

/**
 * The last few calls the app made to a card service, for the developer's
 * debug report.
 *
 * Off unless a developer has turned the developer settings on. Each entry is
 * the method, the host and path (never the query, which can carry ids), the
 * status, and the [JsonShape] of the answer - no header, no token, no value
 * from any body. Kept in memory only, and gone with the process.
 */
object ApiTrace {

    class Entry(
        val atMillis: Long,
        val method: String,
        val url: String,
        /** The HTTP status, or null when the request never got an answer. */
        val status: Int?,
        /** The answer's shape, or the transport failure's class name. */
        val detail: String,
    )

    private const val KEPT = 60

    @Volatile
    var enabled: Boolean = false

    @Volatile
    private var kept: List<Entry> = emptyList()

    /** Oldest first. */
    val entries: List<Entry> get() = kept

    fun record(atMillis: Long, method: String, url: String, status: Int?, detail: String) {
        if (!enabled) return
        // Copy-on-write: two calls landing together may drop one entry, which
        // a diagnostic can live with; nothing here is worth a lock.
        kept = (kept + Entry(atMillis, method, url, status, detail)).takeLast(KEPT)
    }

    fun clear() {
        kept = emptyList()
    }
}
