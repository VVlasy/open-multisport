package app.openmultisport.core.code

import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.HmacAlgorithm
import app.openmultisport.core.model.Symbology
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class CheckInCodeEngineTest {

    @Test
    fun staticCodeNeverExpires() {
        val credential = CheckInCredential.Static(Symbology.CODE_128, "9876543210")
        val rendered = CheckInCodeEngine.render(credential, nowMillis = 1_700_000_000_000)

        assertEquals("9876543210", rendered.payload)
        assertEquals(Symbology.CODE_128, rendered.symbology)
        assertNull(rendered.secondsRemaining)
        assertFalse(rendered.isStale)
        assertFalse(CheckInCodeEngine.needsRefresh(credential, 1_700_000_000_000))
    }

    @Test
    fun rotatingCodeDerivesDigitsAndCountsDown() {
        val credential = CheckInCredential.Rotating(
            symbology = Symbology.QR,
            secretBase32 = Base32.encode("12345678901234567890".ascii()),
            periodSeconds = 30,
            digits = 8,
            algorithm = HmacAlgorithm.SHA1,
            payloadPrefix = "MS-",
        )
        // RFC 6238 vector t=59 -> 94287082, so 20s into the 30s step.
        val rendered = CheckInCodeEngine.render(credential, nowMillis = 59_000)

        assertEquals("MS-94287082", rendered.payload)
        assertEquals(1, rendered.secondsRemaining)
        assertFalse(rendered.isStale, "a derived code is always computable, so never stale")
        assertFalse(
            CheckInCodeEngine.needsRefresh(credential, 59_000),
            "a derived code must never send the watch looking for the phone",
        )
    }

    @Test
    fun issuedCodeGoesStaleAfterItsValidity() {
        val credential = CheckInCredential.Issued(
            symbology = Symbology.QR,
            payload = "one-shot-payload",
            issuedAtMillis = 1_000_000,
            validForSeconds = 60,
        )

        val fresh = CheckInCodeEngine.render(credential, nowMillis = 1_010_000)
        assertEquals(50, fresh.secondsRemaining)
        assertFalse(fresh.isStale)

        val expired = CheckInCodeEngine.render(credential, nowMillis = 1_100_000)
        assertEquals(0, expired.secondsRemaining)
        assertTrue(expired.isStale)
    }

    @Test
    fun issuedCodeAsksForARefreshBeforeItActuallyExpires() {
        val credential = CheckInCredential.Issued(Symbology.QR, "p", issuedAtMillis = 0, validForSeconds = 60)

        assertFalse(CheckInCodeEngine.needsRefresh(credential, 30_000, leadSeconds = 20))
        assertTrue(CheckInCodeEngine.needsRefresh(credential, 41_000, leadSeconds = 20))
    }
}
