package app.openmultisport.core.provider.multisport

import app.openmultisport.core.model.Session
import app.openmultisport.core.net.ApiClient
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.MockRequestHandleScope
import io.ktor.client.engine.mock.respond
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.request.HttpRequestData
import io.ktor.client.request.HttpResponseData
import io.ktor.client.request.forms.FormDataContent
import io.ktor.http.ContentType
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import io.ktor.serialization.kotlinx.json.json
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * The failed-visit poll on the wire: the request exactly as the official app
 * sends it, and both answers the server gives.
 */
class FailedVisitTest {

    private val session = Session("token-1")
    private val requests = mutableListOf<HttpRequestData>()

    private fun provider(answer: MockRequestHandleScope.(HttpRequestData) -> HttpResponseData): MultisportProvider {
        val engine = MockEngine { request ->
            requests += request
            answer(request)
        }
        val http = HttpClient(engine) {
            install(ContentNegotiation) {
                json(Json { ignoreUnknownKeys = true; isLenient = true; explicitNulls = false })
            }
        }
        val endpoints = MultisportEndpoints.CZ
        return MultisportProvider(endpoints, ApiClient(endpoints.baseUrl, client = http))
    }

    @Test
    fun noContentMeansNothingToReport() = runTest {
        val provider = provider { respond("", HttpStatusCode.NoContent) }

        assertNull(provider.checkFailedVisit(session))

        // The request the capture and the decompile agree on: an authorised
        // POST with an empty urlencoded body.
        val request = requests.single()
        assertEquals(HttpMethod.Post, request.method)
        assertTrue(request.url.encodedPath.endsWith("/Notification/GetFailedVisitError"), request.url.toString())
        assertEquals("Bearer token-1", request.headers[HttpHeaders.Authorization])
        val body = request.body
        assertTrue(body is FormDataContent, body::class.simpleName ?: "?")
        assertEquals(0L, body.contentLength)
        assertTrue(body.contentType.toString().startsWith(ContentType.Application.FormUrlEncoded.toString()))
    }

    @Test
    fun aBodyIsTheReadersReason() = runTest {
        val provider = provider {
            respond(
                """{"title":"Entry refused","content":"Already used here today.","registrationStatus":"2"}""",
                HttpStatusCode.OK,
                headersOf(HttpHeaders.ContentType, ContentType.Application.Json.toString()),
            )
        }

        val visit = assertNotNull(provider.checkFailedVisit(session))

        assertEquals("Entry refused", visit.title)
        assertEquals("Already used here today.", visit.content)
        assertEquals("2", visit.registrationStatus)
    }

    @Test
    fun theCSharpCasingIsAcceptedToo() = runTest {
        // Never captured with a body, so the DTO takes the class's own names
        // as well as the camelCase the rest of the API uses.
        val provider = provider {
            respond(
                """{"Title":"Entry refused","Content":"Card suspended.","RegistrationStatus":"5"}""",
                HttpStatusCode.OK,
                headersOf(HttpHeaders.ContentType, ContentType.Application.Json.toString()),
            )
        }

        val visit = assertNotNull(provider.checkFailedVisit(session))
        assertEquals("Entry refused", visit.title)
        assertEquals("Card suspended.", visit.content)
    }

    @Test
    fun anEmptyObjectIsStillNothing() = runTest {
        val provider = provider {
            respond("{}", HttpStatusCode.OK, headersOf(HttpHeaders.ContentType, ContentType.Application.Json.toString()))
        }

        assertNull(provider.checkFailedVisit(session))
    }
}
