package app.openmultisport.core.debug

import app.openmultisport.core.net.ApiClient
import app.openmultisport.core.provider.ProviderException
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** What the API client leaves in the trace for the debug report. */
class ApiTraceRecordingTest {

    private val json = headersOf(HttpHeaders.ContentType, "application/json")

    private fun api(status: HttpStatusCode, body: String) = ApiClient(
        "https://api.example.test",
        client = HttpClient(MockEngine { respond(body, status, json) }),
    )

    @BeforeTest
    fun on() {
        ApiTrace.clear()
        ApiTrace.enabled = true
    }

    @AfterTest
    fun off() {
        ApiTrace.enabled = false
        ApiTrace.clear()
    }

    @Test
    fun aCallIsNotedByPathStatusAndShapeAndTheCallerStillGetsItsBody() = runTest {
        val body = """{"id":987654,"email":"ada@example.test"}"""
        val answer = api(HttpStatusCode.OK, body).getText("/v1/member/me", token = "secret-token", query = mapOf("card" to "4821"))
        assertEquals(body, answer)

        val call = ApiTrace.entries.single()
        assertEquals("GET", call.method)
        assertEquals("https://api.example.test/v1/member/me", call.url)
        assertEquals(200, call.status)
        assertEquals("{id: number, email: email}", call.detail)
        val line = call.url + call.detail
        for (secret in listOf("987654", "ada@", "secret-token", "4821")) assertFalse(line.contains(secret))
    }

    @Test
    fun aRefusedCallIsNotedBeforeItBecomesAnError() = runTest {
        assertFailsWith<ProviderException> {
            api(HttpStatusCode.NotFound, """{"message":"no such member"}""").getText("/v1/member/me")
        }
        val call = ApiTrace.entries.single()
        assertEquals(404, call.status)
        assertEquals("{message: text(14)}", call.detail)
    }

    @Test
    fun nothingIsNotedWhileTracingIsOff() = runTest {
        ApiTrace.enabled = false
        api(HttpStatusCode.OK, "{}").getText("/v1/time")
        assertTrue(ApiTrace.entries.isEmpty())
    }
}
