package app.openmultisport.link

import android.content.Context

/**
 * The looks the app can wear.
 *
 * [OPEN] is this project's own design, and the default. [MULTISPORT] redraws
 * the card screen the way the official MultiSport app draws it - its colours,
 * its white cards on a pale ground, its dark "Generate QR code" pill, the QR
 * on a page of its own - so a receptionist who knows the official app sees
 * the screen they expect. It is a *look*: the data, the custody rules and the
 * code underneath are the same either way.
 */
enum class AppTheme(
    /** Wire form, shared with the watch and with the Apple apps' `appTheme` default. */
    val code: String,
) {
    OPEN("open"),
    MULTISPORT("multisport");

    companion object {
        val default: AppTheme = OPEN

        fun named(code: String?): AppTheme? = code?.let { c -> entries.firstOrNull { it.code == c } }
    }
}

/**
 * Where the chosen look is kept, on the phone and on the watch alike.
 *
 * Same shape as [Localization]: a small preferences file of its own, a
 * revision that is bumped on every change so a running screen knows to
 * rebuild, and one definition compiled into both Android modules. The watch
 * never chooses; it adopts whatever the phone last said, the way it adopts
 * the phone's language, because one person reads both screens.
 */
object Appearance {

    private const val PREFS = "open_multisport_theme"
    private const val KEY_THEME = "appTheme"
    private const val KEY_REVISION = "themeRevision"
    private const val KEY_OFFERED = "themeOffered"

    /** The look in force: the explicit choice, else the default. */
    fun theme(context: Context): AppTheme =
        AppTheme.named(prefs(context).getString(KEY_THEME, null)) ?: AppTheme.default

    /** Whether a look was ever chosen - by the person, or adopted from the phone. */
    fun hasChoice(context: Context): Boolean = prefs(context).contains(KEY_THEME)

    fun setTheme(context: Context, theme: AppTheme) {
        val prefs = prefs(context)
        if (prefs.getString(KEY_THEME, null) == theme.code) return
        prefs.edit()
            .putString(KEY_THEME, theme.code)
            .putInt(KEY_REVISION, prefs.getInt(KEY_REVISION, 0) + 1)
            .apply()
    }

    /** Bumped on every change; a screen that caches it can tell when to rebuild. */
    fun revision(context: Context): Int = prefs(context).getInt(KEY_REVISION, 0)

    /**
     * Whether the one-time "switch to the MultiSport look?" question has been
     * put to the person. Asked once per install, whatever the answer was.
     */
    fun wasOffered(context: Context): Boolean = prefs(context).getBoolean(KEY_OFFERED, false)

    fun markOffered(context: Context) {
        prefs(context).edit().putBoolean(KEY_OFFERED, true).apply()
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
