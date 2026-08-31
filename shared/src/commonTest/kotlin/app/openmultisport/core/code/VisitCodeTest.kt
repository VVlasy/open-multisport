package app.openmultisport.core.code

import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.Symbology
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * Vectors are synthetic (no real card data): the expected strings were produced
 * by an independent Python reimplementation that was itself verified byte-for-
 * byte against codes read off the official app. See docs/API-NOTES.md.
 */
class VisitCodeTest {

    @Test
    fun matches_reference_vector_cz_server_time() {
        val payload = VisitCode.generate(
            cardServiceId = 12345678,
            installationId = "00112233-4455-6677-8899-aabbccddeeff",
            countryCode = "cz",
            countryWindId = 1,
            nowMillis = 1_788_000_000_000L,
            serverTime = true,
        )
        assertEquals(
            "0112345678.63923596800.051034017000085068119102136153170187204221238255" +
                ".099122.1.077121074097052079120066113071054073109101070098100100103120057119061061:",
            payload,
        )
    }

    @Test
    fun matches_reference_vector_cz_device_time() {
        val payload = VisitCode.generate(
            cardServiceId = 12345678,
            installationId = "00112233-4455-6677-8899-aabbccddeeff",
            countryCode = "cz",
            countryWindId = 1,
            nowMillis = 1_788_000_005_000L,
            serverTime = false,
        )
        assertEquals(
            "0112345678.63923596805.051034017000085068119102136153170187204221238255" +
                ".099122.0.115057074085052043120066113071052073097101057089100100103120057119061061:",
            payload,
        )
    }

    @Test
    fun matches_reference_vector_sk_all_ff_guid() {
        val payload = VisitCode.generate(
            cardServiceId = 99,
            installationId = "ffffffff-ffff-ffff-ffff-ffffffffffff",
            countryCode = "sk",
            countryWindId = 2,
            nowMillis = 1_000_000_000_000L,
            serverTime = true,
        )
        assertEquals(
            "0299.63135596800.255255255255255255255255255255255255255255255255" +
                ".115107.1.047051043074109066102053080080102047102052109089070047107056057119061061:",
            payload,
        )
    }

    @Test
    fun net_guid_byte_order_is_dotnet_ToByteArray() {
        // .NET reverses the first three groups; last eight bytes stay as-is.
        val bytes = VisitCode.netGuidBytes("00112233-4455-6677-8899-aabbccddeeff")
        assertEquals(
            listOf(51, 34, 17, 0, 85, 68, 119, 102, 136, 153, 170, 187, 204, 221, 238, 255),
            bytes.map { it.toInt() and 0xFF },
        )
    }

    @Test
    fun counter_is_dotnet_seconds() {
        // 1970-01-01 in .NET tick-seconds is exactly the epoch offset.
        assertEquals(VisitCode.NET_EPOCH_OFFSET_SECONDS, VisitCode.counterFor(0L))
    }

    @Test
    fun engine_renders_multisport_credential() {
        val credential = CheckInCredential.Multisport(
            cardServiceId = 12345678,
            installationId = "00112233-4455-6677-8899-aabbccddeeff",
            countryCode = "cz",
            countryWindId = 1,
        )
        val rendered = CheckInCodeEngine.render(credential, nowMillis = 1_788_000_000_500L)
        assertEquals(Symbology.QR, rendered.symbology)
        assertTrue(rendered.payload.startsWith("0112345678.63923596800."))
        assertTrue(rendered.payload.endsWith(":"))
        assertEquals(false, rendered.isStale)
        assertEquals(1_788_000_001_000L, rendered.expiresAtMillis)
        assertEquals(false, CheckInCodeEngine.needsRefresh(credential, 1_788_000_000_500L))
    }
}
