package app.openmultisport.core.sync

import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.UsageSummary
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * The Garmin messages: every sync carries what the code is drawn from, every
 * stamp is a string, a revoke and a sign-out carry nothing to draw from, and
 * the watch's statements read back the same whether the bridge handed over
 * strings or numbers.
 */
class GarminSyncTest {

    private val id = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"

    private fun snapshot(credential: CheckInCredential) = CardSnapshot(
        generatedAtMillis = 1_700_000_000_000,
        member = Member("m1", "Ada", "Lovelace"),
        card = Card("c1", "Ada Lovelace", "•••• 4821", CardStatus.ACTIVE, "Plus"),
        credential = credential,
        usage = UsageSummary(visitsUsed = 3, visitsAllowed = 8),
        photoVerificationStatus = PhotoVerificationStatus.VERIFIED,
    )

    private val full = CheckInCredential.Multisport(cardServiceId = 4821, installationId = id, countryCode = "cz", countryWindId = 2)

    @Test
    fun aSyncCarriesTheCardAndTheCredential() {
        val message = GarminSync.encodeSync(snapshot(full), custodyAtMillis = 1_700_000_001_000, language = "cs")

        assertEquals(GarminSync.PROTOCOL_VERSION, message[GarminSync.PROTOCOL_KEY])
        assertEquals(CardLocation.PHONE.name, message[GarminSync.CUSTODY_KEY], "every watch is a mirror of the phone")
        assertEquals("1700000001000", message[GarminSync.CUSTODY_AT_KEY], "stamps are strings")
        assertEquals("cs", message[GarminSync.LANGUAGE_KEY])

        val credential = message[GarminSync.CREDENTIAL_KEY] as Map<*, *>
        assertEquals(id.lowercase(), credential["installationId"], "canonical lowercase, as the server spells it")
        assertEquals(4821, credential["cardServiceId"])
        assertEquals("cz", credential["countryCode"])
        assertEquals(2, credential["countryWindId"])

        val card = message[GarminSync.CARD_KEY] as Map<*, *>
        assertFalse(card.containsKey("installationId"), "the card block is public fields only")
        assertEquals("•••• 4821", card["number"])
        assertEquals("Plus", card["plan"])
        assertEquals("Ada Lovelace", card["holder"])
        assertEquals(true, card["active"])
    }

    @Test
    fun aSyncCarriesTheSmallPrint() {
        val message = GarminSync.encodeSync(snapshot(full), 1L, "en")

        assertEquals("ACTIVE", message["cardStatus"])
        assertEquals("VERIFIED", message["photoStatus"])
        assertEquals(3, message["visitsUsed"])
        assertEquals(5, message["visitsRemaining"])
    }

    @Test
    fun withoutAMultisportCredentialTheSyncHasNothingToDrawFrom() {
        val none = GarminSync.encodeSync(snapshot(CheckInCredential.None), 1L, "en")
        assertFalse(none.containsKey(GarminSync.CREDENTIAL_KEY))
        assertTrue(none.containsKey(GarminSync.CARD_KEY), "the card itself is still shown")

        val blank = GarminSync.encodeSync(snapshot(full.copy(installationId = " ")), 1L, "en")
        assertNull(blank[GarminSync.CREDENTIAL_KEY])
    }

    @Test
    fun aMaxFitnessSyncCarriesTheMemberIdAlone() {
        val message = GarminSync.encodeSync(snapshot(CheckInCredential.MaxFitness(memberId = "123456")), 1L, "cs")
        assertEquals(mapOf("memberId" to "123456"), message[GarminSync.CREDENTIAL_KEY])

        val blank = GarminSync.encodeSync(snapshot(CheckInCredential.MaxFitness(memberId = "")), 1L, "cs")
        assertNull(blank[GarminSync.CREDENTIAL_KEY])
    }

    @Test
    fun aRevokeCarriesTheReasonAndNoCredential() {
        val message = GarminSync.encodeRevoke(9L, WatchSync.REASON_CARD_ELSEWHERE, "sk")

        assertEquals(CardLocation.REVOKED.name, message[GarminSync.CUSTODY_KEY])
        assertEquals("9", message[GarminSync.CUSTODY_AT_KEY])
        assertEquals(WatchSync.REASON_CARD_ELSEWHERE, message[GarminSync.REASON_KEY])
        assertFalse(message.containsKey(GarminSync.CREDENTIAL_KEY))
        assertFalse(message.containsKey(GarminSync.CARD_KEY))
    }

    @Test
    fun aSignOutCarriesOnlyTheStamp() {
        val message = GarminSync.encodeSignOut(10L)

        assertEquals(WatchSync.SIGNED_OUT, message[GarminSync.CUSTODY_KEY])
        assertEquals("10", message[GarminSync.CUSTODY_AT_KEY])
        assertEquals(setOf(GarminSync.PROTOCOL_KEY, GarminSync.CUSTODY_KEY, GarminSync.CUSTODY_AT_KEY), message.keys)
    }

    @Test
    fun theWatchsStatementReadsTheSameFromStringsOrNumbers() {
        val fromStrings = GarminSync.decodeStatement(
            mapOf("request" to "checkin", "device" to "w1", "custody" to "PHONE", "custodyAt" to "1700000001000", "hasPhoto" to false),
        )!!
        val fromNumbers = GarminSync.decodeStatement(
            mapOf("request" to "checkin", "device" to "w1", "custody" to "PHONE", "custodyAt" to 1_700_000_001_000L, "hasPhoto" to false),
        )!!

        assertEquals(fromStrings, fromNumbers)
        assertTrue(fromStrings.isCheckIn)
        assertEquals(1_700_000_001_000L, fromStrings.custodyAtMillis)
        assertFalse(fromStrings.hasPhoto)
        assertTrue(fromStrings.hasArt, "a watch that did not say is not asked about")
    }

    @Test
    fun anythingWithoutARequestIsNotOurs() {
        assertNull(GarminSync.decodeStatement(mapOf("custody" to "PHONE")))
        assertTrue(GarminSync.decodeStatement(mapOf("request" to "ack"))!!.isAcknowledgement)
        assertTrue(GarminSync.decodeStatement(mapOf("request" to "snapshot"))!!.wantsSnapshot)
    }
}
