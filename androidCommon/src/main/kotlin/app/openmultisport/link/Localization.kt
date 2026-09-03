package app.openmultisport.link

import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import app.openmultisport.core.provider.multisport.MultisportEndpoints
import java.util.Locale

/**
 * The languages the app is translated into.
 *
 * One per MultiSport region, plus English. The region list is the source: a
 * country the backend serves is a country whose members read that language,
 * and a language with no region behind it would be a translation nobody asked
 * for.
 */
data class AppLanguage(
    /** ISO code, and the name of the `values-xx` folder it resolves to. */
    val code: String,
    /**
     * The language's name *in that language* - the only form a person looking
     * for their own language can be relied on to recognise.
     */
    val endonym: String,
) {
    companion object {
        val english = AppLanguage("en", "English")

        val all: List<AppLanguage> = listOf(
            english,
            AppLanguage("cs", "Čeština"),
            AppLanguage("sk", "Slovenčina"),
            AppLanguage("bg", "Български"),
            AppLanguage("hr", "Hrvatski"),
            AppLanguage("tr", "Türkçe"),
        )

        fun named(code: String?): AppLanguage? = code?.let { c -> all.firstOrNull { it.code == c } }
    }
}

/**
 * Resolves strings against the chosen language rather than the device's.
 *
 * Every Activity wraps its base context through [wrap], which is the one place
 * a configuration override reaches every resource lookup - `stringResource`,
 * plurals, and anything the platform resolves on the app's behalf. Changing
 * the choice means recreating the Activity; [revision] is bumped so a running
 * screen knows to.
 *
 * Shared by the phone and the watch: the wrist mirrors the phone's language,
 * not its own system one, because the person reading both screens is one
 * person and a Czech phone next to an English watch reads as a bug.
 */
object Localization {

    private const val PREFS = "open_multisport_language"
    private const val KEY_LANGUAGE = "appLanguage"
    private const val KEY_REVISION = "languageRevision"

    /** The explicit choice, or null to follow the device. */
    fun preference(context: Context): String? =
        prefs(context).getString(KEY_LANGUAGE, null)

    fun setPreference(context: Context, code: String?) {
        val prefs = prefs(context)
        if (prefs.getString(KEY_LANGUAGE, null) == code) return
        prefs.edit()
            .putString(KEY_LANGUAGE, code)
            .putInt(KEY_REVISION, prefs.getInt(KEY_REVISION, 0) + 1)
            .apply()
    }

    /** Bumped on every change; a screen that caches it can tell when to rebuild. */
    fun revision(context: Context): Int = prefs(context).getInt(KEY_REVISION, 0)

    /** The device's own language, when the app is translated into it. */
    fun deviceLanguage(): AppLanguage? {
        val locales = Resources.getSystem().configuration.locales
        for (index in 0 until locales.size()) {
            AppLanguage.named(locales[index].language)?.let { return it }
        }
        return null
    }

    /** What the app is actually speaking: the choice, else the device's, else English. */
    fun effective(context: Context): AppLanguage =
        AppLanguage.named(preference(context)) ?: deviceLanguage() ?: AppLanguage.english

    fun locale(context: Context): Locale = Locale.forLanguageTag(effective(context).code)

    /**
     * A context whose resources resolve in the effective language. Call from
     * `Activity.attachBaseContext`; a null preference leaves the device's
     * configuration untouched, so the system picks the language as usual.
     */
    fun wrap(base: Context): Context {
        val chosen = AppLanguage.named(preference(base)) ?: return base
        val locale = Locale.forLanguageTag(chosen.code)
        Locale.setDefault(locale)
        val configuration = Configuration(base.resources.configuration)
        configuration.setLocale(locale)
        return base.createConfigurationContext(configuration)
    }

    /**
     * The language a region's members are most likely to want, when the app
     * has it. Driven by the region list's own `lang`, not a second table.
     */
    fun languageForRegion(regionCode: String): AppLanguage? {
        val region = MultisportEndpoints.REGIONS.firstOrNull { it.code == regionCode } ?: return null
        return AppLanguage.named(region.lang)
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
