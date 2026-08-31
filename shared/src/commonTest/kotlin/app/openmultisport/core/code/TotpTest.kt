package app.openmultisport.core.code

import app.openmultisport.core.model.HmacAlgorithm
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals

class TotpTest {

    private val sha1Seed = "12345678901234567890".ascii()
    private val sha256Seed = "12345678901234567890123456789012".ascii()

    @Test
    fun hotpMatchesRfc4226() {
        val expected = listOf(
            "755224", "287082", "359152", "969429", "338314",
            "254676", "287922", "162583", "399871", "520489",
        )
        expected.forEachIndexed { counter, code ->
            assertEquals(code, Totp.hotp(sha1Seed, counter.toLong()), "counter $counter")
        }
    }

    @Test
    fun totpMatchesRfc6238Sha1() {
        val vectors = listOf(
            59L to "94287082",
            1111111109L to "07081804",
            1111111111L to "14050471",
            1234567890L to "89005924",
            2000000000L to "69279037",
            20000000000L to "65353130",
        )
        vectors.forEach { (seconds, code) ->
            assertEquals(code, Totp.totp(sha1Seed, seconds, 30, 8, HmacAlgorithm.SHA1), "t=$seconds")
        }
    }

    @Test
    fun totpMatchesRfc6238Sha256() {
        val vectors = listOf(
            59L to "46119246",
            1111111109L to "68084774",
            1111111111L to "67062674",
            1234567890L to "91819424",
            2000000000L to "90698825",
            20000000000L to "77737706",
        )
        vectors.forEach { (seconds, code) ->
            assertEquals(code, Totp.totp(sha256Seed, seconds, 30, 8, HmacAlgorithm.SHA256), "t=$seconds")
        }
    }

    @Test
    fun secondsRemainingCountsDownWithinTheStep() {
        assertEquals(30, Totp.secondsRemaining(0, 30))
        assertEquals(29, Totp.secondsRemaining(1, 30))
        assertEquals(1, Totp.secondsRemaining(29, 30))
        assertEquals(30, Totp.secondsRemaining(30, 30))
    }

    @Test
    fun codeIsStableWithinAStepAndChangesAcrossIt() {
        // Step-aligned start: 1_000_000_020 is an exact multiple of 30.
        val stepStart = 1_000_000_020L
        val inStep = Totp.totp(sha1Seed, stepStart, 30, 6)
        assertEquals(inStep, Totp.totp(sha1Seed, stepStart + 29, 30, 6), "same step")
        assertNotEquals(inStep, Totp.totp(sha1Seed, stepStart + 30, 30, 6), "next step")
        // Cross-checked against an independent HOTP implementation.
        assertEquals("718332", inStep)
        assertEquals("083818", Totp.totp(sha1Seed, stepStart + 30, 30, 6))
    }
}
