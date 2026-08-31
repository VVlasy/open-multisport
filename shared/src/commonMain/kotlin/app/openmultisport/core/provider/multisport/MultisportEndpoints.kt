package app.openmultisport.core.provider.multisport

/**
 * The MultiSport backend, as mapped in docs/API-NOTES.md.
 *
 * It is data, not code, so a locale change is an edit to one object. Paths on
 * this API carry the country and language as segments
 * (`/api/v1/{country}/{lang}/Controller/Action`), so both are configuration
 * here rather than hardcoded in the provider.
 *
 * Host: `api-mobile.bsinternational.pl` (Benefit Systems international). Auth is
 * an OAuth2 password grant at `/connect/token`; there is no refresh token.
 */
data class MultisportEndpoints(
    val baseUrl: String = "https://api-mobile.bsinternational.pl",

    /** Country and language path segments — Czech is `cz`/`cs`. */
    val country: String = "cz",
    val lang: String = "cs",

    /** OAuth client id observed in the password grant. */
    val clientId: String = "euz-user",

    /** The app sends this exact User-Agent; the API is happier when it matches. */
    val userAgent: String = "MOB-APP/2026082602",

    /** Constant headers the capture showed on every request. */
    val staticHeaders: Map<String, String> = mapOf("Accept-Language" to "en-US,en;q=0.9"),
) {
    val tokenPath: String get() = "/connect/token"
    val logoutPath: String get() = "/connect/logout"
    val utcNowPath: String get() = "/UtcNow"

    fun cardDetailsPath(): String = "/api/v1/$country/$lang/Card/GetUserCardDetails"

    val isConfigured: Boolean get() = !baseUrl.contains(".invalid")

    companion object {
        /** The captured Czech configuration - the default. */
        val CZ = MultisportEndpoints()

        /**
         * An intentionally unresolvable configuration, kept so callers can
         * represent "no backend selected" without a null. Its `.invalid` host
         * fails loudly rather than reaching a real server.
         */
        val NOT_YET_CAPTURED = MultisportEndpoints(baseUrl = "https://api.unknown.invalid")
    }
}
