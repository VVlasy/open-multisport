package app.openmultisport.core.debug

import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.Member
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** The debug report says what shape things are and never what they contain. */
class DebugReportTest {

    @Test
    fun aShapeNamesFieldsAndKindsButNoValues() {
        val shape = JsonShape.ofText(
            """{"id":123456,"first_name":"Ada","active":true,"branch":{"name":"Brno"},"tags":["a","b"],"photo":null,"empty":[]}""",
        )
        assertEquals("{id: number, first_name: text(3), active: true, branch: {name: text(4)}, tags: [2 × text(1)], photo: null, empty: []}", shape)
        assertFalse(shape.contains("Ada"))
        assertFalse(shape.contains("123456"))
    }

    @Test
    fun aStringSaysWhatKindOfTextItIsAndNotWhatItSays() {
        assertEquals("link to cdn.example.test", JsonShape.kindOf("https://cdn.example.test/members/77/photo.jpg?sig=abc"))
        assertEquals("path(21)", JsonShape.kindOf("/uploads/77/photo.jpg "))
        assertEquals("path(21)", JsonShape.kindOf("uploads/77/photo.jpeg"))
        assertEquals("date", JsonShape.kindOf("1990-04-12"))
        assertEquals("date and time", JsonShape.kindOf("2026-12-06 10:20:30"))
        assertEquals("digits(9)", JsonShape.kindOf("420555000"))
        assertEquals("email", JsonShape.kindOf("ada@example.test"))
        assertEquals("data(22)", JsonShape.kindOf("data:image/png;base64,"))
        assertEquals("encoded(64)", JsonShape.kindOf("a".repeat(64)))
        assertEquals("encoded jpeg(4004)", JsonShape.kindOf("/9j/" + "A".repeat(4000)))
        assertEquals("encoded png(4005)", JsonShape.kindOf("iVBOR" + "A".repeat(4000)))
        assertEquals("text(12)", JsonShape.kindOf("Ada Lovelace"))
        assertEquals("text(empty)", JsonShape.kindOf("  "))
    }

    @Test
    fun noAndYesWrittenAsNumbersAreShown() {
        assertEquals("{active: 1, banned: 0, id: number}", JsonShape.ofText("""{"active":1,"banned":0,"id":834551}"""))
    }

    @Test
    fun aBodyThatIsNotJsonSaysOnlyHowLongItWas() {
        assertEquals("not JSON (9 characters)", JsonShape.ofText("<html>..."))
        assertEquals("an empty body", JsonShape.ofText(" "))
    }

    @Test
    fun nothingIsRecordedUnlessTracingIsOn() {
        ApiTrace.clear()
        ApiTrace.enabled = false
        ApiTrace.record(1, "GET", "https://example.test/a", 200, "{}")
        assertTrue(ApiTrace.entries.isEmpty())

        ApiTrace.enabled = true
        repeat(70) { ApiTrace.record(it.toLong(), "GET", "https://example.test/$it", 200, "{}") }
        assertEquals(60, ApiTrace.entries.size)
        assertEquals("https://example.test/69", ApiTrace.entries.last().url)
        ApiTrace.enabled = false
        ApiTrace.clear()
    }

    @Test
    fun theReportCarriesTheCardsStateAndNoneOfItsContents() {
        val snapshot = CardSnapshot(
            generatedAtMillis = 1_000,
            member = Member("m-77", "Ada", "Lovelace"),
            card = Card("c-77", "Ada Lovelace", "4821 9000", CardStatus.ACTIVE, "Gold"),
            credential = CheckInCredential.MaxFitness(memberId = "987654"),
        )
        val report = DebugReport.build(
            title = "Debug report",
            nowMillis = 61_000,
            facts = listOf("Version" to "1.3 (7)"),
            cards = listOf(DebugReport.summary("Max Fitness (live)", signedIn = true, status = "ready", snapshot = snapshot, nowMillis = 61_000)),
        )
        assertTrue(report.contains("Version: 1.3 (7)"))
        assertTrue(report.contains("credential: MaxFitness (QR)"))
        assertTrue(report.contains("card status: ACTIVE"))
        assertTrue(report.contains("snapshot age: 60s"))
        for (secret in listOf("Ada", "Lovelace", "987654", "4821", "Gold", "m-77", "c-77")) {
            assertFalse(report.contains(secret), "the report must not contain $secret")
        }
    }
}
