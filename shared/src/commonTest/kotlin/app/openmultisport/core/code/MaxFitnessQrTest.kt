package app.openmultisport.core.code

import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.Symbology
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

/**
 * Pins the Max Fitness QR against an OpenSSL-generated reference so it stays
 * byte-compatible with the Membex reader. The vector was produced by replaying
 * the app's exact scheme: `{"memberId":123456,"time":1700000000000}`,
 * manual pre-pad, AES-256-CBC with a second PKCS#7 layer, IV prepended, Base64.
 */
class MaxFitnessQrTest {

    private val appKey = "a8F@3k!5Lm*1N#2q\$r7T%4jP^6dZ&0wx".encodeToByteArray()
    private val iv = ByteArray(16) { it.toByte() } // 00 01 .. 0f

    @Test
    fun payloadJsonMatchesJsStringify() {
        assertEquals(
            "{\"memberId\":123456,\"time\":1700000000000}",
            MaxFitnessQr.payloadJson("123456", 1_700_000_000_000L),
        )
    }

    @Test
    fun nonNumericMemberIdIsQuoted() {
        assertEquals(
            "{\"memberId\":\"ab-12\",\"time\":42}",
            MaxFitnessQr.payloadJson("ab-12", 42L),
        )
    }

    @Test
    fun encryptsToOpenSslReferenceVector() {
        val json = MaxFitnessQr.payloadJson("123456", 1_700_000_000_000L)
        val qr = MaxFitnessQr.encryptData(json, appKey, iv)
        assertEquals(
            "AAECAwQFBgcICQoLDA0OD7QxIawwp1/kJmEpMRKcoT1ncwJigou9uGaTJ4tE7eu6N5a/I3R/pDTkngtBHmYzgXEcKH3tLcT1e69BrjfN9Gk=",
            qr,
        )
    }

    @Test
    fun randomIvMakesEachTokenDifferButStaysValidLength() {
        val a = MaxFitnessQr.buildMemberQrValue("123456", 1_700_000_000_000L)
        val b = MaxFitnessQr.buildMemberQrValue("123456", 1_700_000_000_000L)
        // Random IV per call, so two tokens for the same input differ.
        assertNotEquals(a, b)
        // IV(16) + ciphertext(64: 48 pre-padded + a 16-byte PKCS#7 block) = 80
        // bytes -> 108 base64 chars.
        assertEquals(108, a.length)
    }

    @Test
    fun credentialRendersThroughTheCodeEngine() {
        val credential = CheckInCredential.MaxFitness(symbology = Symbology.QR, memberId = "123456")
        val rendered = CheckInCodeEngine.render(credential, nowMillis = 1_700_000_000_000L)
        assertEquals(Symbology.QR, rendered.symbology)
        assertTrue(rendered.payload.isNotEmpty())
        assertEquals(false, rendered.isStale)
        // Never needs a network round-trip: the watch can render it offline.
        assertEquals(false, CheckInCodeEngine.needsRefresh(credential, 1_700_000_000_000L))
    }
}
