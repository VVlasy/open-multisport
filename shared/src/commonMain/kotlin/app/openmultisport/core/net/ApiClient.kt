package app.openmultisport.core.net

import app.openmultisport.core.SystemClock
import app.openmultisport.core.debug.ApiTrace
import app.openmultisport.core.debug.JsonShape
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.platformHttpClient
import app.openmultisport.core.runCatchingCancellable
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.provider.ProviderException
import io.ktor.client.HttpClient
import io.ktor.client.call.body
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.plugins.logging.LogLevel
import io.ktor.client.plugins.logging.Logging
import io.ktor.client.request.forms.FormDataContent
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.request.parameter
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.http.Parameters
import io.ktor.client.statement.HttpResponse
import io.ktor.client.statement.bodyAsText
import io.ktor.client.statement.request
import io.ktor.http.ContentType
import io.ktor.http.HttpStatusCode
import io.ktor.http.contentType
import io.ktor.serialization.kotlinx.json.json
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.serialization.json.Json

/**
 * Thin JSON-over-HTTP helper shared by the network-backed providers.
 *
 * Note the logging level: [LogLevel.INFO] records method, URL and status but
 * never headers or bodies. Raising it to HEADERS would print the bearer token
 * into the device log, which on a phone is readable by tooling you don't
 * control. Use the capture tooling for payloads instead.
 */
class ApiClient(
    baseUrl: String,
    userAgent: String = "open-multisport/0.1",
    staticHeaders: Map<String, String> = emptyMap(),
    enableLogging: Boolean = false,
    timeoutMillis: Long = 20_000,
    client: HttpClient? = null,
) {
    @PublishedApi
    internal val baseUrl: String = baseUrl.trimEnd('/')

    @PublishedApi
    internal val userAgent: String = userAgent

    @PublishedApi
    internal val staticHeaders: Map<String, String> = staticHeaders

    @PublishedApi
    internal val http: HttpClient = client ?: platformHttpClient {
        expectSuccess = false
        install(ContentNegotiation) {
            json(
                Json {
                    ignoreUnknownKeys = true
                    isLenient = true
                    explicitNulls = false
                    // Without this, kotlinx drops every property whose value
                    // equals its declared default - so `phoneBrand = "Apple"`
                    // and `privacyPolicyAgreementAccepted = true` were simply
                    // absent from the wire while the DTO looked complete. A
                    // capture of the official app next to ours is what showed
                    // it. The server is entitled to assume its own contract.
                    encodeDefaults = true
                },
            )
        }
        install(HttpTimeout) {
            requestTimeoutMillis = timeoutMillis
            connectTimeoutMillis = 10_000
            socketTimeoutMillis = 20_000
        }
        if (enableLogging) {
            install(Logging) { level = LogLevel.INFO }
        }
    }

    suspend inline fun <reified T> getJson(
        path: String,
        token: String? = null,
        query: Map<String, String> = emptyMap(),
    ): T = call {
        http.get(baseUrl + path) {
            applyCommonHeaders(token)
            query.forEach { (key, value) -> parameter(key, value) }
        }
    }

    suspend inline fun <reified Req, reified Res> postJson(
        path: String,
        body: Req,
        token: String? = null,
    ): Res = call {
        http.post(baseUrl + path) {
            applyCommonHeaders(token)
            // Spelled exactly as the official app spells it. `withCharset`
            // writes "UTF-8"; theirs is lowercase. Charset tokens are
            // case-insensitive per RFC 9110, so this changes nothing on the
            // wire that matters - it just stops the diff against their capture
            // reporting a difference on every single request forever.
            contentType(ContentType.Application.Json.withParameter("charset", "utf-8"))
            setBody(body)
        }
    }

    /**
     * `application/x-www-form-urlencoded` POST - the shape an OAuth token
     * endpoint expects. The response is still decoded as JSON.
     */
    suspend inline fun <reified Res> postForm(
        path: String,
        form: Map<String, String>,
        token: String? = null,
    ): Res = call {
        http.post(baseUrl + path) {
            applyCommonHeaders(token)
            setBody(
                FormDataContent(
                    Parameters.build { form.forEach { (key, value) -> append(key, value) } },
                ),
            )
        }
    }

    /**
     * [postForm] for an endpoint that answers `204` when it has nothing to
     * say - null then. An empty [form] sends an empty urlencoded body, which
     * is exactly the official app's `EmptyBodyUrlEncoded`.
     */
    suspend inline fun <reified Res> postFormOrNull(
        path: String,
        form: Map<String, String>,
        token: String? = null,
    ): Res? = callOrNull {
        http.post(baseUrl + path) {
            applyCommonHeaders(token)
            setBody(
                FormDataContent(
                    Parameters.build { form.forEach { (key, value) -> append(key, value) } },
                ),
            )
        }
    }

    suspend fun postEmpty(path: String, token: String? = null) {
        val response = http.post(baseUrl + path) { applyCommonHeaders(token) }
        ensureSuccess(response)
    }

    /**
     * A plain-text GET, for an endpoint that answers with a bare string rather
     * than JSON - Max Fitness's `/v1/time` returns Unix seconds as text. Status
     * failures still become provider errors; the body is returned verbatim.
     */
    suspend fun getText(
        path: String,
        token: String? = null,
        query: Map<String, String> = emptyMap(),
    ): String {
        val response = perform {
            http.get(baseUrl + path) {
                applyCommonHeaders(token)
                query.forEach { (key, value) -> parameter(key, value) }
            }
        }
        return response.bodyAsText()
    }

    @PublishedApi
    internal fun io.ktor.client.request.HttpRequestBuilder.applyCommonHeaders(token: String?) {
        header("User-Agent", userAgent)
        header("Accept", "application/json")
        staticHeaders.forEach { (name, value) -> header(name, value) }
        token?.let { header("Authorization", "Bearer $it") }
    }

    /** Runs a request, turning transport and status failures into provider errors. */
    @PublishedApi
    internal suspend inline fun <reified T> call(request: () -> HttpResponse): T = decode(perform(request))

    /**
     * [call] for an endpoint whose "nothing to report" is `204 No Content`:
     * null then, the decoded body otherwise. The official app's client maps
     * NoContent to `default(T)` the same way; the failed-visit poll is the one
     * caller, and it asks every few seconds.
     */
    @PublishedApi
    internal suspend inline fun <reified T> callOrNull(request: () -> HttpResponse): T? {
        val response = perform(request)
        if (response.status == HttpStatusCode.NoContent) return null
        return decode(response)
    }

    @PublishedApi
    internal suspend inline fun perform(request: () -> HttpResponse): HttpResponse {
        val response = try {
            request()
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (failure: ProviderException) {
            throw failure
        } catch (failure: Throwable) {
            ApiTrace.record(SystemClock.nowMillis(), "?", baseUrl, null, failure::class.simpleName ?: "failure")
            throw ProviderException(FailureReason.NETWORK, failure.message ?: "network request failed", failure)
        }
        trace(response)
        ensureSuccess(response)
        return response
    }

    /**
     * Notes the call for the developer's debug report - see [ApiTrace]: the
     * method, the address without its query, the status and the answer's
     * shape. Only while tracing is on, and never allowed to fail the call.
     */
    @PublishedApi
    internal suspend fun trace(response: HttpResponse) {
        if (!ApiTrace.enabled) return
        runCatchingCancellable {
            val url = response.request.url
            ApiTrace.record(
                atMillis = SystemClock.nowMillis(),
                method = response.request.method.value,
                url = "${url.protocol.name}://${url.host}${url.encodedPath}",
                status = response.status.value,
                detail = JsonShape.ofText(response.bodyAsText()),
            )
        }
    }

    @PublishedApi
    internal suspend inline fun <reified T> decode(response: HttpResponse): T =
        try {
            response.body()
        } catch (cancellation: CancellationException) {
            throw cancellation
        } catch (failure: Throwable) {
            throw ProviderException(
                FailureReason.PROTOCOL,
                "could not decode ${response.status.value} response from ${response.request.url}",
                failure,
            )
        }

    @PublishedApi
    internal suspend fun ensureSuccess(response: HttpResponse) {
        val status = response.status.value
        if (status in 200..299) return
        val detail = runCatchingCancellable { response.bodyAsText().take(500) }.getOrDefault("")
        throw when (status) {
            401, 403 -> ProviderAuthException("authentication rejected ($status) $detail")
            429 -> ProviderException(FailureReason.RATE_LIMITED, "rate limited ($status) $detail")
            in 500..599 -> ProviderException(FailureReason.SERVER, "server error ($status) $detail")
            else -> ProviderException(FailureReason.UNKNOWN, "unexpected status $status $detail")
        }
    }

    fun close() {
        http.close()
    }
}
