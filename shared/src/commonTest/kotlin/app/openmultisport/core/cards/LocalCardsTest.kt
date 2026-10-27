package app.openmultisport.core.cards

import app.openmultisport.core.model.Symbology
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class LocalCardsTest {

    private fun problem(result: Result<*>): LocalCardProblem? =
        (result.exceptionOrNull() as? LocalCardException)?.problem

    @Test
    fun `name and payload are trimmed and required`() {
        assertEquals(LocalCardProblem.NAME_EMPTY, problem(LocalCards.prepare("  ", "x", Symbology.QR, nowMillis = 1)))
        assertEquals(LocalCardProblem.PAYLOAD_EMPTY, problem(LocalCards.prepare("Gym", " \n", Symbology.QR, nowMillis = 1)))
        val card = LocalCards.prepare(" Gym ", " abc ", Symbology.QR, note = " n ", nowMillis = 1).getOrThrow()
        assertEquals("Gym", card.name)
        assertEquals("abc", card.payload)
        assertEquals("n", card.note)
    }

    @Test
    fun `ean13 check digit matches the published example`() {
        // GS1's worked example: 400638133393 -> 1
        assertEquals('1', LocalCards.eanCheckDigit("400638133393"))
        assertEquals("4006381333931", LocalCards.normalisePayload("4006381333931", Symbology.EAN_13).getOrThrow())
        assertEquals("4006381333931", LocalCards.normalisePayload("4006 3813 3393", Symbology.EAN_13).getOrThrow())
    }

    @Test
    fun `ean13 refuses letters, wrong lengths and a wrong check digit`() {
        assertEquals(LocalCardProblem.EAN_NOT_DIGITS, problem(LocalCards.normalisePayload("40063813339A", Symbology.EAN_13)))
        assertEquals(LocalCardProblem.EAN_WRONG_LENGTH, problem(LocalCards.normalisePayload("12345", Symbology.EAN_13)))
        assertEquals(LocalCardProblem.EAN_BAD_CHECK_DIGIT, problem(LocalCards.normalisePayload("4006381333932", Symbology.EAN_13)))
    }

    @Test
    fun `code128 takes ascii only`() {
        assertEquals("MEMBER-42", LocalCards.normalisePayload("MEMBER-42", Symbology.CODE_128).getOrThrow())
        assertEquals(LocalCardProblem.CODE128_NOT_ASCII, problem(LocalCards.normalisePayload("člen", Symbology.CODE_128)))
    }

    @Test
    fun `an unknown colour falls back to the first and a known one is kept uppercase`() {
        assertEquals("1B7F5B", LocalCards.prepare("g", "p", Symbology.QR, colorHex = "nope", nowMillis = 1).getOrThrow().colorHex)
        assertEquals("2A5BD7", LocalCards.prepare("g", "p", Symbology.QR, colorHex = "2a5bd7", nowMillis = 1).getOrThrow().colorHex)
    }

    @Test
    fun `ids differ between calls`() {
        val ids = (1..50).map { LocalCards.newId(1_000L) }.toSet()
        assertTrue(ids.size == 50)
    }
}
