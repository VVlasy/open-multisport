package app.openmultisport.core.cards

import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.model.Symbology
import kotlinx.serialization.Serializable

/**
 * A card the person typed or scanned in themselves: a name and a fixed code.
 *
 * This is the other kind of card the app holds, next to the one a provider
 * account supplies. It has no account behind it and no server to ask - the
 * code is whatever is printed on the plastic, drawn as the symbology the
 * reader at that gym expects - so it never expires, never needs the network
 * and belongs to no sign-in. It survives signing out of a provider and goes
 * only with a factory reset.
 */
@Serializable
data class LocalCard(
    val id: String,
    /** What the person calls it: the gym, the chain, the card. */
    val name: String,
    /** The exact string the reader scans. */
    val payload: String,
    val symbology: Symbology,
    /** Anything printed on the card worth keeping - a member number, say. Shown, never scanned. */
    val note: String = "",
    /** The tile colour, as `RRGGBB` without a hash; one of [LocalCards.COLOURS] by default. */
    val colorHex: String = LocalCards.COLOURS.first(),
    val createdAtMillis: Long,
) {
    /** The code as the screens draw it. Fixed, so never stale and never counting down. */
    fun render(): RenderedCode = RenderedCode(
        payload = payload,
        symbology = symbology,
        secondsRemaining = null,
        expiresAtMillis = null,
        isStale = false,
    )
}

/** What is wrong with a card someone is about to save, if anything. */
enum class LocalCardProblem {
    NAME_EMPTY,
    PAYLOAD_EMPTY,
    /** EAN-13 is digits only: twelve, and the checksum is added, or thirteen. */
    EAN_NOT_DIGITS,
    EAN_WRONG_LENGTH,
    EAN_BAD_CHECK_DIGIT,
    /** Code 128 carries ASCII only. */
    CODE128_NOT_ASCII,
}

object LocalCards {

    /** The symbologies a person can pick by hand, in the order offered. */
    val SYMBOLOGIES: List<Symbology> = listOf(
        Symbology.QR,
        Symbology.CODE_128,
        Symbology.EAN_13,
        Symbology.PDF_417,
        Symbology.AZTEC,
    )

    /** Tile colours, `RRGGBB`. Chosen to read well as a card with white text. */
    val COLOURS: List<String> = listOf(
        "1B7F5B", // green, the app's own
        "2A5BD7", // blue
        "7A3DB8", // violet
        "C2410C", // orange
        "B4232C", // red
        "0E7490", // teal
        "4B5563", // slate
        "111827", // near black
    )

    /**
     * Checks a card and returns the saved form - the payload trimmed, an
     * EAN-13 completed with its check digit - or the first problem found.
     */
    fun prepare(
        name: String,
        payload: String,
        symbology: Symbology,
        note: String = "",
        colorHex: String = COLOURS.first(),
        id: String? = null,
        nowMillis: Long,
    ): Result<LocalCard> {
        val cleanName = name.trim()
        if (cleanName.isEmpty()) return Result.failure(LocalCardException(LocalCardProblem.NAME_EMPTY))
        val cleanPayload = normalisePayload(payload, symbology).getOrElse { return Result.failure(it) }
        return Result.success(
            LocalCard(
                id = id ?: newId(nowMillis),
                name = cleanName,
                payload = cleanPayload,
                symbology = symbology,
                note = note.trim(),
                colorHex = colorHex.takeIf { it.matches(Regex("[0-9A-Fa-f]{6}")) }?.uppercase() ?: COLOURS.first(),
                createdAtMillis = nowMillis,
            ),
        )
    }

    /**
     * [prepare] for Swift, where a Kotlin `Result` does not cross the bridge:
     * exactly one of [LocalCardOutcome.card] and [LocalCardOutcome.problem] is set.
     */
    fun prepareOrProblem(
        name: String,
        payload: String,
        symbology: Symbology,
        note: String,
        colorHex: String,
        id: String?,
        nowMillis: Long,
    ): LocalCardOutcome {
        val result = prepare(name, payload, symbology, note, colorHex, id, nowMillis)
        return result.fold(
            onSuccess = { LocalCardOutcome(card = it, problem = null) },
            onFailure = { LocalCardOutcome(card = null, problem = (it as? LocalCardException)?.problem ?: LocalCardProblem.PAYLOAD_EMPTY) },
        )
    }

    /** The symbology with this [Symbology.name], for callers that hold the name as a string. */
    fun symbologyNamed(name: String): Symbology? = Symbology.entries.firstOrNull { it.name == name }

    /** The payload as it will be scanned, or why it cannot be. */
    fun normalisePayload(payload: String, symbology: Symbology): Result<String> {
        val trimmed = payload.trim()
        if (trimmed.isEmpty()) return Result.failure(LocalCardException(LocalCardProblem.PAYLOAD_EMPTY))
        return when (symbology) {
            Symbology.EAN_13 -> {
                // Spaces are how people copy a number off a card; they are not part of it.
                val digits = trimmed.replace(" ", "")
                if (!digits.all { it in '0'..'9' }) return Result.failure(LocalCardException(LocalCardProblem.EAN_NOT_DIGITS))
                when (digits.length) {
                    12 -> Result.success(digits + eanCheckDigit(digits))
                    13 -> if (eanCheckDigit(digits.substring(0, 12)) == digits[12]) Result.success(digits)
                    else Result.failure(LocalCardException(LocalCardProblem.EAN_BAD_CHECK_DIGIT))
                    else -> Result.failure(LocalCardException(LocalCardProblem.EAN_WRONG_LENGTH))
                }
            }
            Symbology.CODE_128 ->
                if (trimmed.all { it.code in 0..127 }) Result.success(trimmed)
                else Result.failure(LocalCardException(LocalCardProblem.CODE128_NOT_ASCII))
            else -> Result.success(trimmed)
        }
    }

    /** The EAN/GTIN check digit for twelve digits. */
    fun eanCheckDigit(twelve: String): Char {
        var sum = 0
        for ((index, character) in twelve.withIndex()) {
            val digit = character - '0'
            sum += if (index % 2 == 0) digit else digit * 3
        }
        return '0' + (10 - sum % 10) % 10
    }

    /**
     * An id unique enough for a list on one phone: the clock plus random
     * bits, as hex. Not a UUID on purpose - the common Kotlin one is still
     * experimental, and nothing compares these ids across devices.
     */
    fun newId(nowMillis: Long): String =
        nowMillis.toString(16) + "-" + kotlin.random.Random.nextLong().toULong().toString(16)
}

class LocalCardException(val problem: LocalCardProblem) : Exception(problem.name)

/** See [LocalCards.prepareOrProblem]. */
data class LocalCardOutcome(val card: LocalCard?, val problem: LocalCardProblem?)
