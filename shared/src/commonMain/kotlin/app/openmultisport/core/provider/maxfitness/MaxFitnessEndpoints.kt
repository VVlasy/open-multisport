package app.openmultisport.core.provider.maxfitness

/**
 * The Max Fitness backend (Membex), as mapped in docs/MAXFITNESS.md.
 *
 * Host `api.membex.cz`, tenant/company **124**. Like [MultisportEndpoints] this
 * is data, not code, so a tenant or host change is an edit to one object. Auth
 * is a bearer token from `POST /member/auth`; there is no refresh token, so the
 * client replays the login from stored credentials (see
 * `ProviderCapabilities.sessionRefresh`).
 *
 * [apiKey] is the `X-Api-Key` shipped in every install - a shared app key, not a
 * per-user secret; the displayed QR's AES key lives in [MaxFitnessQr]. See the
 * security notes in docs/MAXFITNESS.md.
 */
data class MaxFitnessEndpoints(
    val baseUrl: String = "https://api.membex.cz",
    val companyId: Int = 124,

    /** Sent as `X-Api-Key` on every request. */
    val apiKey: String = "06c58ae0-ce07-414e-82f9-3f38c4018d04",

    val userAgent: String = "open-multisport/0.1",

    /** `Accept-Language` the API reads; first segment only, default Czech. */
    val lang: String = "cs",
) {
    /** Constant headers the capture showed on every request. */
    val staticHeaders: Map<String, String>
        get() = mapOf(
            "X-Api-Key" to apiKey,
            // The shipped app always sends "android"; it is telemetry the server
            // records, not a gate, so matching the known-good value avoids any
            // chance of an unknown-platform rejection.
            "X-Application-Platform" to "android",
            "Accept-Language" to lang,
        )

    /**
     * Member paths are company-scoped: `/v1/company/<id>/member/...`. The bare
     * `/member/auth` the handoff listed answers 404; the company-scoped one is
     * the API (checked against the live server: an empty sign-in gets
     * "Email and password are required" there).
     */
    private val memberBase: String get() = "/v1/company/$companyId/member"

    /** `POST {email,password}` → `{ token }` (the bearer). */
    val authPath: String get() = "$memberBase/auth"

    /** `GET` current member profile; the `id` is what the QR encodes. */
    val mePath: String get() = "$memberBase/me"

    /** `GET` every gym of the chain, keyed by id: name, street, city - no coordinates. Needs no sign-in. */
    val branchesPath: String get() = "/v1/company/$companyId/branch?type=fitness&partners=1"

    /** Where the gyms' pictures are served from, by the file name the list gives. */
    fun branchPhotoUrl(file: String): String = "$baseUrl/upload/$file"

    /** `GET` plain-text Unix **seconds**; anchors the QR's clock. */
    val timePath: String get() = "/v1/time"

    val isConfigured: Boolean get() = !baseUrl.contains(".invalid")

    companion object {
        val CZ = MaxFitnessEndpoints()

        /** "No backend selected" that fails loudly rather than hitting a server. */
        val NOT_CONFIGURED = MaxFitnessEndpoints(baseUrl = "https://api.unknown.invalid")
    }
}
