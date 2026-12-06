package app.openmultisport.core.provider.multisport

/**
 * A MultiSport region: the [code]/[lang] path segments plus a display name.
 *
 * These are the countries the official app ships (from `CountriesConfiguration`).
 * The list is public so the phone and watch UIs can offer a region picker from
 * one source of truth.
 */
data class MultisportRegion(
    val code: String,
    val lang: String,
    val displayName: String,
    /**
     * The international dialling prefix, without a leading `+` or `00`.
     *
     * The API wants a phone number as digits only, internationally prefixed
     * with `00` - a capture of the official app sends `00420…` where this app
     * was sending `+420 123 456 789`. Someone typing their own number into a
     * text field will not do that, so the client has to.
     */
    val diallingCode: String = "",

    /**
     * Where somebody without a card goes to get one, on this region's own
     * portal. Empty where the address has not been confirmed - a sign-up link
     * pointing at the wrong country is worse than no link, and these are
     * separate national sites rather than one address with a country segment.
     */
    val signUpUrl: String = "",

    /**
     * The region's own public pages, verified by loading each national site -
     * these are five separate businesses with five separate domains and no
     * shared path scheme, so every address here was read off its own footer.
     * Empty means unverified, and the row simply is not offered.
     */
    val aboutUrl: String = "",
    val faqUrl: String = "",
    val termsUrl: String = "",
    val privacyUrl: String = "",
)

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
    /** This region's international dialling prefix, for [normalisePhoneNumber]. */
    val diallingCode: String
        get() = REGIONS.firstOrNull { it.code == country }?.diallingCode ?: ""

    val tokenPath: String get() = "/connect/token"
    val logoutPath: String get() = "/connect/logout"
    val utcNowPath: String get() = "/UtcNow"

    fun cardDetailsPath(): String = "/api/v1/$country/$lang/Card/GetUserCardDetails"

    // ── Places (anonymous, read-only) ─────────────────────────────────
    /** `POST {}` → every partner place's id and coordinates: the map feed. */
    fun facilityClusterPath(): String = "/api/v1/$country/$lang/Facility/cluster"
    /** `GET` one place in full: name, address, contacts. */
    fun facilityDetailsPath(id: String): String = "/api/v2/$country/$lang/Facility/$id"

    fun photoVerificationStatusPath(installationId: String): String =
        "/api/v1/$country/$lang/Card/GetUserPhotoVerificationStatus?PhoneInstallationId=$installationId"

    // ── Notifications (v2) ────────────────────────────────────────────
    fun pushNotificationListPath(): String = "/api/v2/$country/$lang/Notification/GetPushNotificationList"
    fun unseenCountPath(lookbackDays: Int = 30): String =
        "/api/v2/$country/$lang/Notification/GetUnseenNotificationCount?lookbackDays=$lookbackDays"
    fun updateNotificationStatusPath(): String = "/api/v2/$country/$lang/Notification/UpdatePushNotificationStatus"
    fun upsertConsentsPath(): String = "/api/v2/$country/$lang/Notification/UpsertUserNotificationConsents"
    /** Polled while the code is on screen; `204` unless a reader just refused the card. */
    fun failedVisitErrorPath(): String = "/api/v2/$country/$lang/Notification/GetFailedVisitError"

    // ── Photo change (v1, Register) ──────────────────────────────────
    fun checkPhotoChangeLimitPath(): String = "/api/v1/$country/$lang/Register/CheckIfPhotoChangeLimitHasBeenExceeded"
    fun submitPhotoChangePath(): String = "/api/v1/$country/$lang/Register/SubmitPhotoChange"

    // ── Device registration (v1, read-only) ──────────────────────────
    fun checkMatchingDevicePath(): String = "/api/v1/$country/$lang/Register/CheckMatchingLastDeviceRegistration"
    fun currentInstallationPath(): String = "/api/v1/$country/$lang/Register/GetCurrentPhoneInstallationForUser"
    fun smsViaEmailAllowedPath(): String = "/api/v1/$country/$lang/Register/IsSmsCodeViaEmailAllowed"

    // ── Card setup: SMS device registration + virtual-access claim ────
    // [MUTATES THE ACCOUNT] These register THIS device (a fresh install GUID)
    // and move the card's virtual access onto it. Used only by the "generate
    // new device id" login mode. See docs/DEVICE-FLOWS.md.
    fun sendSmsViaEmailPath(): String = "/api/v1/$country/$lang/Register/SendSmsViaEmail"
    fun smsVerificationCodePath(): String = "/api/v1/$country/$lang/Register/GetSmsVerificationCode"
    fun confirmSmsVerificationCodePath(): String = "/api/v1/$country/$lang/Register/ConfirmSmsVerificationCode"
    fun assignVirtualAccessPath(): String = "/api/v1/$country/$lang/Card/AssignVirtualAccess"

    val isConfigured: Boolean get() = !baseUrl.contains(".invalid")

    companion object {
        /** The captured Czech configuration - the default. */
        val CZ = MultisportEndpoints()

        /** Every region the app supports, for a region picker. */
        val REGIONS: List<MultisportRegion> = listOf(
            MultisportRegion(
                "cz", "cs", "Czech Republic", "420",
                signUpUrl = "https://my.multisport.cz/verificationcard",
                aboutUrl = "https://multisport.cz/o-multisportu/",
                faqUrl = "https://multisport.cz/faq/",
                termsUrl = "https://multisport.cz/podminky-uzivani/",
                privacyUrl = "https://multisport.cz/ochrana-osobnich-informaci/",
            ),
            MultisportRegion(
                "sk", "sk", "Slovakia", "421",
                aboutUrl = "https://multi-sport.sk/o-nas/",
                faqUrl = "https://multi-sport.sk/faq/",
                termsUrl = "https://multi-sport.sk/podmienky-uzivania-karty-multisport/",
                privacyUrl = "https://multi-sport.sk/ochrana-informacii/",
            ),
            MultisportRegion(
                "bg", "bg", "Bulgaria", "359",
                aboutUrl = "https://mymultisport.benefitsystems.bg/about-us/",
                faqUrl = "https://mymultisport.benefitsystems.bg/faq/",
                termsUrl = "https://mymultisport.benefitsystems.bg/terms-of-use/",
                privacyUrl = "https://mymultisport.benefitsystems.bg/gdpr/",
            ),
            MultisportRegion(
                "hr", "hr", "Croatia", "385",
                aboutUrl = "https://benefitsystems.hr/o-nama/",
                faqUrl = "https://benefitsystems.hr/faq/",
                termsUrl = "https://benefitsystems.hr/multisport-uvjeti-koristenja/",
                privacyUrl = "https://benefitsystems.hr/politika-privatnosti/",
            ),
            MultisportRegion(
                "tr", "tr", "Turkey", "90",
                aboutUrl = "https://benefitsystems.com.tr/hakkimizda/",
                faqUrl = "https://benefitsystems.com.tr/sikca-sorulan-sorular/",
                termsUrl = "https://benefitsystems.com.tr/kullanim-kosullari/",
                privacyUrl = "https://benefitsystems.com.tr/aydinlatma-metni/",
            ),
        )

        /** Endpoints for a country code (its language segment comes with it). */
        fun forCountry(code: String): MultisportEndpoints {
            val region = REGIONS.firstOrNull { it.code.equals(code, ignoreCase = true) } ?: REGIONS.first()
            return MultisportEndpoints(country = region.code, lang = region.lang)
        }

        /**
         * An intentionally unresolvable configuration, kept so callers can
         * represent "no backend selected" without a null. Its `.invalid` host
         * fails loudly rather than reaching a real server.
         */
        val NOT_YET_CAPTURED = MultisportEndpoints(baseUrl = "https://api.unknown.invalid")
    }
}
