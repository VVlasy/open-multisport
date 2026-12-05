package app.openmultisport.core.provider.multisport

import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.provider.ProviderException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * The token endpoint answers a mistyped password with five hundred characters
 * of OAuth JSON. What a member reads instead is decided here, so it is pinned
 * here - the bodies below are the real ones, copied from the app's own screen.
 */
class SignInErrorTest {

    private fun translate(message: String, reason: FailureReason = FailureReason.UNKNOWN) =
        MultisportProvider.translateSignInFailure(ProviderException(reason, message)).message

    @Test
    fun aWrongPasswordSaysSo() {
        val body = """authentication rejected (401) {
          "error": "invalid_client",
          "error_description": "Could not find user or password does not match",
          "error_uri": "https://documentation.openiddict.com/errors/ID2024"
        }"""
        assertEquals("That email or password wasn't accepted.", translate(body))
    }

    @Test
    fun emptyCredentialsAskForThem() {
        val body = """unexpected status 400 {
          "error": "invalid_request",
          "error_description": "The mandatory 'username' and/or 'password' parameters are missing.",
          "error_uri": "https://documentation.openiddict.com/errors/ID2059"
        }"""
        assertEquals("Enter your email and password.", translate(body))
    }

    @Test
    fun aServerProblemIsNotBlamedOnTheMember() {
        val translated = translate("server error (503) upstream unavailable", FailureReason.SERVER)
        assertEquals("The provider's server had a problem. Try again shortly.", translated)
    }

    @Test
    fun anythingUnrecognisedIsPassedThroughRatherThanInvented() {
        // Better a verbatim oddity than a confident sentence about something
        // the app has never seen.
        val raw = "unexpected status 418 teapot"
        assertEquals(raw, translate(raw))
    }

    @Test
    fun theCodeIsReadFromTheBodyNotTheStatusLine() {
        // A 401 whose body says the request was malformed is a malformed
        // request, whatever the status says.
        assertTrue(
            translate("""authentication rejected (401) {"error":"invalid_request"}""")!!
                .startsWith("Enter your email")
        )
    }
}
