package app.openmultisport.core.provider.multisport

/**
 * The country table the MultiSport app ships, transcribed from
 * `Bsi.App.Mobile.Configuration.CountriesConfiguration`.
 *
 * Two things here feed the check-in code: [windId] is the numeric id that
 * prefixes the QR (Czech = 1, so a Czech code starts `01`), and [lang] is the
 * language segment in the API path (`/api/v1/{code}/{lang}/...`). Neither is
 * derivable from the country code alone, which is why the table is copied
 * verbatim rather than guessed.
 */
internal data class MsCountry(
    val code: String,
    val windId: Int,
    val lang: String,
)

internal object MsCountries {
    val all: List<MsCountry> = listOf(
        MsCountry(code = "bg", windId = 3, lang = "bg"),
        MsCountry(code = "hr", windId = 9, lang = "hr"),
        MsCountry(code = "cz", windId = 1, lang = "cs"),
        MsCountry(code = "sk", windId = 2, lang = "sk"),
        MsCountry(code = "tr", windId = 12, lang = "tr"),
    )

    fun byCode(code: String?): MsCountry? =
        code?.let { c -> all.firstOrNull { it.code.equals(c, ignoreCase = true) } }

    /** Wind id for a country code, or 0 if unknown (an invalid code fails loudly at the reader). */
    fun windId(code: String?): Int = byCode(code)?.windId ?: 0

    fun lang(code: String?): String = byCode(code)?.lang ?: "en"
}
