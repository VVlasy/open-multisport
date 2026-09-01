package app.openmultisport.core.provider.multisport

import kotlin.test.Test
import kotlin.test.assertEquals

/**
 * Pins the shape a capture of the official app showed on the wire, next to
 * what this app had been sending when `ConfirmSmsVerificationCode` returned a
 * bare 500.
 */
class PhoneNumberTest {

    @Test
    fun theFormTheOfficialAppSends() {
        // 14 digits, `00` prefix, nothing else - measured from the capture.
        val expected = "00420123456789"

        assertEquals(expected, normalisePhoneNumber("+420 123 456 789", "420"))
        assertEquals(expected, normalisePhoneNumber("+420123456789", "420"))
        assertEquals(expected, normalisePhoneNumber("00420123456789", "420"))
        assertEquals(expected, normalisePhoneNumber("00420 123 456 789", "420"))
        assertEquals(expected, normalisePhoneNumber("+420 (123) 456-789", "420"))
        assertEquals(expected, normalisePhoneNumber("  +420123456789  ", "420"))
    }

    @Test
    fun aNationalNumberGetsTheRegionsPrefix() {
        // What someone actually types when asked for their own number.
        assertEquals("00420123456789", normalisePhoneNumber("123 456 789", "420"))
        assertEquals("00421123456789", normalisePhoneNumber("123456789", "421"))
    }

    @Test
    fun aLeadingNationalTrunkZeroIsNotCarriedIntoTheInternationalForm() {
        assertEquals("00420123456789", normalisePhoneNumber("0123456789", "420"))
    }

    @Test
    fun aNumberThatAlreadyCarriesItsOwnPrefixKeepsIt() {
        // A Czech-region member may hold a Slovak number; guessing otherwise
        // would corrupt a number that was already right.
        assertEquals("00421123456789", normalisePhoneNumber("+421 123 456 789", "420"))
        assertEquals("00421123456789", normalisePhoneNumber("00421123456789", "420"))
    }

    @Test
    fun aBareCountryCodeWithNoPlusIsTreatedAsInternational() {
        assertEquals("00420123456789", normalisePhoneNumber("420 123 456 789", "420"))
    }

    @Test
    fun withNoRegionPrefixKnownTheDigitsAreLeftAlone() {
        assertEquals("123456789", normalisePhoneNumber("123 456 789", ""))
    }

    @Test
    fun anEmptyNumberStaysEmptyRatherThanBecomingAPrefix() {
        assertEquals("", normalisePhoneNumber("", "420"))
        assertEquals("", normalisePhoneNumber("   ", "420"))
    }

    @Test
    fun theOsVersionIsTheMajorComponentAlone() {
        // The app sends `deviceInfo.Version.Major.ToString()` at every site
        // (SmsAuthenticationViewModel, NewPhoneViewModel, LoginViewModel), so
        // it can never produce a dotted string. This app was sending one.
        assertEquals("26", majorVersion("26.6.1"))
        assertEquals("18", majorVersion("18.0"))
        assertEquals("15", majorVersion("15"))
        assertEquals("26", majorVersion(" 26.6.1 "))
    }

    @Test
    fun anUnparseableVersionIsSentAsItIsRatherThanAsNothing() {
        // Better a value the server rejects legibly than an empty string.
        assertEquals("unknown", majorVersion("unknown"))
    }

    @Test
    fun everyShippedRegionKnowsItsDiallingCode() {
        // A missing one silently disables national-form normalisation for that
        // country, which is exactly the bug this file exists for.
        val missing = MultisportEndpoints.REGIONS.filter { it.diallingCode.isEmpty() }
        assertEquals(emptyList(), missing.map { it.code })
    }

    @Test
    fun theEndpointsExposeTheirRegionsDiallingCode() {
        assertEquals("420", MultisportEndpoints.forCountry("cz").diallingCode)
        assertEquals("421", MultisportEndpoints.forCountry("sk").diallingCode)
    }
}
