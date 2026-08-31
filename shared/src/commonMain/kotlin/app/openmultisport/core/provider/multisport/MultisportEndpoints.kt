package app.openmultisport.core.provider.multisport

/**
 * Everything about the MultiSport backend that the capture has to establish.
 *
 * It is data, not code, so that filling it in after a capture session is an
 * edit to one object rather than a rewrite of the provider. `analyze.py` emits
 * `api/observed/endpoints.kt.txt` in a shape you can copy straight in here.
 *
 * The default base URL is deliberately an RFC 2606 `.invalid` host: if it is
 * ever left unset the request fails to resolve loudly instead of quietly
 * reaching some real server.
 */
data class MultisportEndpoints(
    val baseUrl: String = "https://api.unknown.invalid",

    // --- auth -------------------------------------------------------------
    val login: String = "/api/v1/auth/login",
    val refresh: String = "/api/v1/auth/refresh",
    val logout: String = "/api/v1/auth/logout",

    // --- card and code ----------------------------------------------------
    val profile: String = "/api/v1/profile",
    val card: String = "/api/v1/card",
    val checkInCode: String = "/api/v1/card/code",

    // --- history ----------------------------------------------------------
    val visits: String = "/api/v1/visits",
    val usage: String = "/api/v1/usage",

    // --- request shaping --------------------------------------------------
    /**
     * Several apps' APIs reject requests whose User-Agent does not look like
     * the app. If the capture shows that, put the observed value here.
     */
    val userAgent: String = "open-multisport/0.1",
    /** Extra constant headers the capture showed on every request. */
    val staticHeaders: Map<String, String> = emptyMap(),
    /** Query parameter names for pagination, as observed. */
    val pageParameter: String = "page",
    val pageSizeParameter: String = "size",
) {
    val isConfigured: Boolean get() = !baseUrl.contains(".invalid")

    companion object {
        /**
         * Fill this in from `api/observed/inventory.md` once you have captured
         * the API, and record the reasoning in docs/API-NOTES.md.
         */
        val NOT_YET_CAPTURED = MultisportEndpoints()
    }
}
