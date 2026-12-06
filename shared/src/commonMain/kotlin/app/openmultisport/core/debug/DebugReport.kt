package app.openmultisport.core.debug

import app.openmultisport.core.model.CardSnapshot

/**
 * The developer's debug report, as text: what the app is, what state each
 * card is in, and the recent server calls from [ApiTrace].
 *
 * Built in one place so the iPhone and Android apps export the same thing.
 * It is meant to be sent to whoever is helping with a fault, so it carries no
 * secret and nothing personal: no token, password, card or member number,
 * name, email or device id - states, kinds and field names only. The one
 * free text is the status a caller passes in, which may be an error message.
 */
object DebugReport {

    /**
     * @param facts the app's own lines, in order: version, device, settings.
     * @param cards one summary per card, from [summary].
     */
    fun build(title: String, nowMillis: Long, facts: List<Pair<String, String>>, cards: List<String>): String = buildString {
        appendLine(title)
        appendLine("Generated at $nowMillis (epoch millis)")
        appendLine("No tokens or passwords are in this file. Server answers and cards are given by field name and kind only;")
        appendLine("the one free text is an error message, as the app showed it.")
        appendLine()
        appendLine("== App ==")
        facts.forEach { (name, value) -> appendLine("$name: $value") }
        appendLine()
        appendLine("== Cards ==")
        if (cards.isEmpty()) appendLine("none")
        cards.forEach { appendLine(it) }
        appendLine()
        appendLine("== Server calls (oldest first) ==")
        val calls = ApiTrace.entries
        if (calls.isEmpty()) appendLine("none recorded - calls are recorded only while developer settings are on")
        calls.forEach { call ->
            val ago = ((nowMillis - call.atMillis) / 1000).coerceAtLeast(0)
            appendLine("${ago}s ago  ${call.method} ${call.url}  ->  ${call.status ?: "no answer"}")
            appendLine("    ${call.detail}")
        }
    }

    /** One account card's state: what the snapshot holds, by kind. */
    fun summary(label: String, signedIn: Boolean, status: String, snapshot: CardSnapshot?, nowMillis: Long): String = buildString {
        appendLine("-- $label --")
        appendLine("signed in: $signedIn")
        appendLine("status: $status")
        if (snapshot == null) {
            append("snapshot: none")
            return@buildString
        }
        appendLine("snapshot age: ${snapshot.ageMillis(nowMillis) / 1000}s")
        appendLine("credential: ${snapshot.credential::class.simpleName} (${snapshot.credential.symbology.name})")
        appendLine("card status: ${snapshot.card.status.name}")
        appendLine("card has: " + present(
            "holder name" to snapshot.card.holderName,
            "number" to snapshot.card.displayNumber,
            "plan" to snapshot.card.planName,
            "valid until" to snapshot.card.validUntilMillis,
            "art" to snapshot.card.imageUrl,
            "photo" to snapshot.card.photoUrl,
            "activated at" to snapshot.card.activatedAtMillis,
        ))
        appendLine("member: ${if (snapshot.member != null) "present" else "none"}")
        appendLine("usage: ${if (snapshot.usage != null) "present" else "none"}")
        appendLine("recent visits: ${snapshot.recentVisits.size}")
        append("photo status: ${snapshot.photoVerificationStatus?.name ?: "none"}")
    }

    private fun present(vararg fields: Pair<String, Any?>): String {
        val has = fields.filter { (_, value) -> value != null && value.toString().isNotBlank() }.map { it.first }
        val lacks = fields.map { it.first } - has.toSet()
        return "${has.ifEmpty { listOf("nothing") }.joinToString(", ")}; missing: ${lacks.ifEmpty { listOf("nothing") }.joinToString(", ")}"
    }
}
