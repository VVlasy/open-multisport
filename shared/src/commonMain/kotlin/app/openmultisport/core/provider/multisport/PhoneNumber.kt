package app.openmultisport.core.provider.multisport

/**
 * Puts a phone number into the form the MultiSport API is sent by its own app.
 *
 * A capture of the official app beside this one settled what that is: digits
 * only, internationally prefixed with `00` — `00420123456789`, where this app
 * had been sending `+420 123 456 789` verbatim from the text field. Both were
 * accepted by `GetSmsVerificationCode`, so the SMS arrived either way and the
 * difference only surfaced a step later.
 *
 * The rules, in order:
 *
 *  - a leading `+` becomes `00`, so `+420…` and `00420…` converge
 *  - everything that is not a digit is dropped: spaces, dashes, brackets
 *  - a number with no international prefix at all gets the region's, because
 *    someone typing their own number types the national form
 *
 * A number that already carries a prefix is left with the one it has: guessing
 * that a Czech-region member cannot have a Slovak number would be worse than
 * sending what they typed.
 */
internal fun normalisePhoneNumber(raw: String, diallingCode: String): String {
    val trimmed = raw.trim()
    val digits = buildString {
        if (trimmed.startsWith("+")) append("00")
        for (character in trimmed) if (character.isDigit()) append(character)
    }

    if (digits.isEmpty()) return digits
    if (digits.startsWith("00")) return digits
    if (diallingCode.isNotEmpty() && digits.startsWith(diallingCode)) return "00$digits"
    if (diallingCode.isEmpty()) return digits
    return "00$diallingCode${digits.trimStart('0')}"
}

/**
 * The major version alone, which is what the official app reports.
 *
 * It sends `26` where this app was sending `26.6.1`. Harmless if the server
 * stores it as text and fatal if it parses it as a number, and there is no way
 * to tell from outside which it does — so match the app.
 */
internal fun majorVersion(raw: String): String =
    raw.trim().takeWhile { it.isDigit() }.ifEmpty { raw.trim() }
