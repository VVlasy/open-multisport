package app.openmultisport.core.provider.maxfitness

import kotlinx.serialization.json.Json
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull

/**
 * The member profile, read wherever the id sits: the handoff did not give the
 * response's shape, so every plausible one has to yield the same member.
 */
class MaxFitnessMemberDtoTest {

    private fun dto(json: String) = MaxFitnessMemberDto(Json.parseToJsonElement(json))

    @Test
    fun readsAFlatProfile() {
        val member = dto("""{"id":123456,"first_name":"Ada","last_name":"Lovelace"}""")
        assertEquals("123456", member.idContent)
        assertEquals("Ada Lovelace", member.holderName)
    }

    @Test
    fun readsAProfileUnderAWrapper() {
        assertEquals("42", dto("""{"data":{"id":42,"name":"Ada Lovelace"}}""").idContent)
        assertEquals("Ada Lovelace", dto("""{"data":{"id":42,"name":"Ada Lovelace"}}""").holderName)
        assertEquals("42", dto("""{"member":{"id":"42"}}""").idContent)
        assertEquals("42", dto("""{"data":{"member":{"member_id":42}}}""").idContent)
    }

    @Test
    fun anIdAtTheTopWinsOverOneFurtherDown() {
        assertEquals("1", dto("""{"id":1,"data":{"id":2}}""").idContent)
    }

    @Test
    fun aProfileWithNoIdSaysWhatItHasWithoutItsValues() {
        val member = dto("""{"status":"ok","profile":{"email":"ada@example.com","number":7}}""")
        assertNull(member.idContent)
        assertEquals("{status, profile: {email, number}}", member.shape)
        assertFalse(member.shape.contains("ada@example.com"))
    }

    @Test
    fun onlyABanIsReadAsBarredAndNotTheActiveFlag() {
        assertEquals(false, dto("""{"member":{"id":1,"active":1,"banned":0}}""").banned)
        assertEquals(true, dto("""{"member":{"id":1,"active":1,"banned":1}}""").banned)
        // No paid membership, still let in: not barred.
        assertEquals(false, dto("""{"member":{"id":1,"active":0,"banned":0}}""").banned)
        assertNull(dto("""{"member":{"id":1,"active":0}}""").banned)
    }

    @Test
    fun thePhotoIsALinkOrAShortPathOnTheServer() {
        val base = "https://api.example.test/"
        assertEquals("https://cdn.example.test/p.jpg", dto("""{"member":{"id":1,"image":"https://cdn.example.test/p.jpg"}}""").photoUrl(base))
        assertEquals("https://api.example.test/files/p.jpg", dto("""{"member":{"id":1,"image":"/files/p.jpg"}}""").photoUrl(base))
        // The approved picture wins; the member's own stands in when there is none.
        assertEquals("https://a.test/1.jpg", dto("""{"member":{"id":1,"image":"https://a.test/1.jpg","custom_image":"https://a.test/2.jpg"}}""").photoUrl(base))
        assertEquals("https://a.test/2.jpg", dto("""{"member":{"id":1,"image":"","custom_image":"https://a.test/2.jpg"}}""").photoUrl(base))
        assertNull(dto("""{"member":{"id":1}}""").photoUrl(base))
    }

    @Test
    fun aPictureSentInlineIsNotMistakenForAPathAndIsHandedOverAsItIs() {
        // An encoded JPEG begins with a slash, as a path does.
        val jpeg = "/9j/" + "A".repeat(4000)
        val inline = dto("""{"member":{"id":1,"image":"$jpeg","custom_image":"x"}}""")
        assertNull(inline.photoUrl("https://api.example.test"))
        assertEquals(jpeg, inline.photoBase64)

        val png = "iVBOR" + "A".repeat(4000)
        assertEquals(png, dto("""{"member":{"id":1,"image":"data:image/png;base64,$png"}}""").photoBase64)
        assertEquals(png, dto("""{"member":{"id":1,"image":"","custom_image":"$png"}}""").photoBase64)
        assertNull(dto("""{"member":{"id":1,"image":"/files/p.jpg"}}""").photoBase64)
    }

    @Test
    fun aPhotoAwaitingApprovalIsShownAheadOfTheApprovedOne() {
        val old = "/9j/" + "A".repeat(4000)
        val new = "/9j/" + "B".repeat(4000)
        val waiting = dto("""{"member":{"id":1,"image":"$old","custom_image":"$new","custom_image_state":"pending"}}""")
        assertEquals(true, waiting.photoAwaitingApproval)
        assertEquals(new, waiting.photoBase64)

        for (settled in listOf("approved", "Accepted", "rejected", "declined")) {
            val ruled = dto("""{"member":{"id":1,"image":"$old","custom_image":"$new","custom_image_state":"$settled"}}""")
            assertEquals(false, ruled.photoAwaitingApproval, settled)
            assertEquals(old, ruled.photoBase64, settled)
        }
        // No new photo: nothing is waiting, whatever the state says.
        assertEquals(false, dto("""{"member":{"id":1,"image":"$old","custom_image":"","custom_image_state":"pending"}}""").photoAwaitingApproval)
    }

    @Test
    fun aMemberWithNoPassHasNoneAndTheirCreditIsRead() {
        val member = dto("""{"member":{"id":1,"wallet":{"total_deposit":150.5,"total_bonus":0},"season_tickets":{},"season_tickets_past":{}}}""")
        assertNull(member.pass)
        assertEquals(150.5, member.credit)
        assertNull(dto("""{"member":{"id":1}}""").credit)
        assertNull(dto("""{"member":{"id":1,"season_tickets":[]}}""").pass)
    }

    @Test
    fun aPassIsReadFromTheShapesItIsLikelyToTake() {
        // A list of passes, named and dated on the entry.
        val listed = dto("""{"member":{"id":1,"season_tickets":[{"id":9,"name":"Open 12M","valid_to":"2027-01-31"}]}}""").pass!!
        assertEquals("Open 12M", listed.name)
        assertEquals(1801439999000L, listed.validUntilMillis)

        // Keyed by id, with the name on the product inside.
        val keyed = dto("""{"member":{"id":1,"season_tickets":{"77":{"season_ticket":{"title":"Student"},"expires_at":"2027-01-31 12:00:00"}}}}""").pass!!
        assertEquals("Student", keyed.name)
        assertEquals(1801396800000L, keyed.validUntilMillis)

        // Something is there but nothing in it is recognised: still a pass.
        val unknown = dto("""{"member":{"id":1,"season_tickets":[{"x":1}]}}""").pass!!
        assertNull(unknown.name)
        assertNull(unknown.validUntilMillis)
    }
}
