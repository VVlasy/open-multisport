package app.openmultisport.core.provider.multisport

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * Pins the wire shape of the consent upsert.
 *
 * Both bugs this file exists for were fields silently missing from the body
 * while the Kotlin read correctly: first `encodeDefaults = false` dropping
 * everything that equalled its default, then `explicitNulls = false` dropping a
 * null. The server answers a missing key with a bare 500, so nothing about the
 * failure points at the cause - hence a test that looks at the bytes.
 */
class ConsentBodyTest {

    /** The same configuration `ApiClient` installs. */
    private val json = Json {
        ignoreUnknownKeys = true
        isLenient = true
        explicitNulls = false
        encodeDefaults = true
    }

    private fun encode(marketing: Boolean?, system: Boolean?): String =
        json.encodeToString(
            UpsertNotificationConsentsRequestDto.serializer(),
            UpsertNotificationConsentsRequestDto(
                endUserAccountId = 102860,
                deviceToken = "token",
                marketingConsent = marketing?.let { JsonPrimitive(it) } ?: JsonNull,
                systemConsent = system?.let { JsonPrimitive(it) } ?: JsonNull,
                mobileAppLanguage = "cs",
            ),
        )

    @Test
    fun leavingAConsentAloneSendsTheKeyWithANullValue() {
        // Not an absent key. The official app sends `"marketingConsent": null`,
        // and omitting it is what the 500 was.
        val body = encode(marketing = null, system = null)

        assertTrue(body.contains("\"marketingConsent\":null"), body)
        assertTrue(body.contains("\"systemConsent\":null"), body)
    }

    @Test
    fun recordingADecisionSendsTheBoolean() {
        val body = encode(marketing = false, system = true)

        assertTrue(body.contains("\"marketingConsent\":false"), body)
        assertTrue(body.contains("\"systemConsent\":true"), body)
    }

    @Test
    fun everyFieldTheOfficialAppSendsIsPresent() {
        // Measured from a capture of the official app: five keys, and one of
        // them equals its declared default, which an earlier build dropped.
        val body = encode(marketing = null, system = null)

        for (key in listOf(
            "endUserAccountId",
            "deviceToken",
            "marketingConsent",
            "systemConsent",
            "mobileAppLanguage",
        )) {
            assertTrue(body.contains("\"$key\""), "missing $key in $body")
        }
    }

    @Test
    fun aValueEqualToItsDefaultIsStillSent() {
        // The regression that broke ConfirmSmsVerificationCode with a 500:
        // kotlinx omits a property whose value equals its declared default
        // unless encodeDefaults is on.
        val body = json.encodeToString(
            ConfirmSmsVerificationCodeRequestDto.serializer(),
            ConfirmSmsVerificationCodeRequestDto(
                phoneNumber = "00420123456789",
                verificationCode = 1234,
                phoneInstallationId = "id",
                phoneBrand = "Apple",
                phoneModel = "iPhone",
                phoneName = "iPhone",
                osVersionNumber = "26",
            ),
        )

        assertTrue(body.contains("\"phoneBrand\":\"Apple\""), body)
        assertTrue(
            body.contains("\"proceedWhenPhoneNumberAssignedToDifferentAccount\":false"),
            body,
        )
    }

    @Test
    fun thePhoneNumberGoesOutInTheFormTheApiIsSent() {
        val body = json.encodeToString(
            GetSmsVerificationCodeRequestDto.serializer(),
            GetSmsVerificationCodeRequestDto(
                phoneNumber = normalisePhoneNumber("+420 123 456 789", "420"),
                osVersionNumber = majorVersion("26.6.1"),
            ),
        )

        assertTrue(body.contains("\"phoneNumber\":\"00420123456789\""), body)
        assertTrue(body.contains("\"osVersionNumber\":\"26\""), body)
        // Both consents are declared with defaults and both must survive.
        assertTrue(body.contains("\"privacyPolicyAgreementAccepted\""), body)
        assertTrue(body.contains("\"marketingContentAgreementAccepted\""), body)
    }

    @Test
    fun theMatchingCheckNamesTheDeviceItAsksAbout() {
        val body = json.encodeToString(
            CheckMatchingDeviceRequestDto.serializer(),
            CheckMatchingDeviceRequestDto(
                phoneInstallationId = "local-id",
                phoneBrand = "Apple",
                phoneModel = "iPhone17,1",
                phoneName = "iPhone",
                osVersion = "26",
            ),
        )

        assertEquals(
            true,
            body.contains("\"phoneInstallationId\":\"local-id\""),
            body,
        )
        assertTrue(body.contains("\"osVersion\":\"26\""), body)
    }
}
