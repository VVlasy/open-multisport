package app.openmultisport.core.sync

import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceFingerprint
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.WatchSignInRequest
import app.openmultisport.core.model.WatchVerificationRequest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * The Garmin messages: the id crosses the link exactly once each way, every
 * stamp is a string, and the watch's statements read back the same whether
 * the bridge handed over strings or numbers.
 */
class GarminSyncTest {

    private val id = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"

    private fun snapshot(credential: CheckInCredential) = CardSnapshot(
        generatedAtMillis = 1_700_000_000_000,
        member = Member("m1", "Ada", "Lovelace"),
        card = Card("c1", "Ada Lovelace", "•••• 4821", CardStatus.ACTIVE, "Plus"),
        credential = credential,
    )

    private val full = CheckInCredential.Multisport(cardServiceId = 4821, installationId = id.uppercase(), countryCode = "cz", countryWindId = 2)

    @Test
    fun theTransferCarriesTheIdOnceAndTheCardWithoutIt() {
        val message = GarminSync.encodeTransfer(snapshot(full), custodyAtMillis = 1_700_000_001_000, language = "cs")!!

        val credential = message[GarminSync.CREDENTIAL_KEY] as Map<*, *>
        assertEquals(id, credential["installationId"], "canonical lowercase, as the server spells it")
        assertEquals(4821, credential["cardServiceId"])
        val card = message[GarminSync.CARD_KEY] as Map<*, *>
        assertFalse(card.containsKey("installationId"), "the card block is public fields only")
        assertEquals("•••• 4821", card["number"])
        assertEquals(true, card["active"])
        assertEquals("1700000001000", message[GarminSync.CUSTODY_AT_KEY], "stamps are strings")
        assertEquals("1700000000000", message[GarminSync.VERIFIED_AT_KEY], "the lease runs from the refresh")
        assertEquals(DeviceFingerprint.of(id), message[GarminSync.FINGERPRINT_KEY])
        assertEquals(CardLocation.WATCH.name, message[GarminSync.CUSTODY_KEY])
        assertEquals("cs", message[GarminSync.LANGUAGE_KEY])
    }

    @Test
    fun aWithheldCardCannotBeHandedOver() {
        assertNull(GarminSync.encodeTransfer(snapshot(full.withheld()), 1L, "en"), "no id, no hand-off")
        assertNull(GarminSync.encodeTransfer(snapshot(CheckInCredential.None), 1L, "en"))
    }

    @Test
    fun aSyncNeverCarriesTheIdButSaysWhetherThePhoneHasIt() {
        val message = GarminSync.encodeSync(snapshot(full), 5L, "en", phoneHoldsInstallationId = true)

        assertFalse(message.toString().contains(id, ignoreCase = true))
        assertEquals(true, message[GarminSync.HAS_INSTALLATION_ID_KEY])
        assertEquals(CardLocation.PHONE.name, message[GarminSync.CUSTODY_KEY])
        assertEquals("5", message[GarminSync.CUSTODY_AT_KEY])
        assertNotNull(message[GarminSync.CARD_KEY])

        val waiting = GarminSync.encodeSync(snapshot(full.withheld()), 6L, "en", phoneHoldsInstallationId = false)
        assertEquals(false, waiting[GarminSync.HAS_INSTALLATION_ID_KEY])
    }

    @Test
    fun theAttestationIsFingerprintAndTimeOnly() {
        val message = GarminSync.encodeAttest(DeviceFingerprint.of(id), 1_700_000_002_000, 1_700_000_001_000)

        assertEquals(CardLocation.WATCH.name, message[GarminSync.ATTEST_KEY])
        assertEquals("1700000002000", message[GarminSync.VERIFIED_AT_KEY])
        assertEquals("1700000001000", message[GarminSync.CUSTODY_AT_KEY], "the stored stamp, not a fresh one")
        assertFalse(message.toString().contains(id, ignoreCase = true))
    }

    @Test
    fun theWatchesStatementReadsBackFromStringsOrNumbers() {
        val fromStrings = GarminSync.decodeStatement(
            mapOf("request" to "ack", "device" to "garmin-1", "custody" to "PHONE", "custodyAt" to "1700000001000", "returnedInstallationId" to id),
        )!!
        assertTrue(fromStrings.isAcknowledgement)
        assertEquals("garmin-1", fromStrings.deviceId)
        assertEquals(1_700_000_001_000, fromStrings.custodyAtMillis)
        assertEquals(id, fromStrings.returnedInstallationId)

        val fromNumbers = GarminSync.decodeStatement(mapOf("request" to "checkin", "custodyAt" to 42L, "returnedInstallationId" to ""))!!
        assertTrue(fromNumbers.isCheckIn)
        assertEquals(42L, fromNumbers.custodyAtMillis)
        assertNull(fromNumbers.returnedInstallationId, "blank is absent")

        assertNull(GarminSync.decodeStatement(mapOf("something" to "else")), "not one of ours")
    }

    @Test
    fun theVerificationRequestIsUrlHeadersAndField() {
        val request = WatchVerificationRequest("https://h/x", mapOf("Authorization" to "Bearer t"), "currentVAPhoneInstallationId")
        val encoded = GarminSync.encodeVerification(request)
        assertEquals("https://h/x", encoded["url"])
        assertEquals(mapOf("Authorization" to "Bearer t"), encoded["headers"])
        assertEquals("currentVAPhoneInstallationId", encoded["idField"])
    }

    @Test
    fun theSignInRequestIsTheFormAndTheFieldsOfTheAnswer() {
        val request = WatchSignInRequest("https://h/token", mapOf("Content-Type" to "application/x-www-form-urlencoded"), mapOf("username" to "u", "password" to "p"), "access_token", "expires_in")
        val encoded = GarminSync.encodeSignIn(request)
        assertEquals("https://h/token", encoded["url"])
        assertEquals(mapOf("username" to "u", "password" to "p"), encoded["form"])
        assertEquals("access_token", encoded["tokenField"])
        assertEquals("expires_in", encoded["expiresField"])
        assertNull(GarminSync.encodeSignIn(request.copy(expiresField = null))["expiresField"], "no lifetime field when the answer has none")
    }

    @Test
    fun theWatchSaysWhenItsTokenStoppedWorking() {
        val stale = GarminSync.decodeStatement(mapOf("request" to "checkin", "verifyStatus" to 401))!!
        assertTrue(stale.needsFreshVerification)
        val fine = GarminSync.decodeStatement(mapOf("request" to "checkin", "verifyStatus" to 200))!!
        assertFalse(fine.needsFreshVerification)
        assertEquals(0, GarminSync.decodeStatement(mapOf("request" to "checkin"))!!.verifyStatus)
    }

    @Test
    fun theAppIdMatchesTheManifestShape() {
        assertEquals(32, GarminSync.APP_ID.length)
        assertTrue(GarminSync.APP_ID.all { it in "0123456789abcdef" })
    }
}
