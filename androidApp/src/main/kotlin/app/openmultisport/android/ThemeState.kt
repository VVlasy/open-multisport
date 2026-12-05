package app.openmultisport.android

import android.content.Context
import app.openmultisport.link.AppTheme
import app.openmultisport.link.Appearance
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * The chosen look, as something a running screen can watch.
 *
 * [Appearance] is the record; this is the live copy of it, so switching the
 * look in Settings redraws the whole app in place rather than recreating the
 * Activity the way a language change must. One for the process: the Activity
 * and the Settings dialog shown before sign-in read the same value.
 */
object ThemeState {

    private val _theme = MutableStateFlow(AppTheme.default)
    val theme: StateFlow<AppTheme> = _theme.asStateFlow()

    /** Reads the stored choice. Called once, before the first frame. */
    fun load(context: Context) {
        _theme.value = Appearance.theme(context)
    }

    /** Records the choice, redraws, and tells the watch. */
    fun set(context: Context, theme: AppTheme) {
        Appearance.setTheme(context, theme)
        _theme.value = theme
        WearLink.get(context).sendPreferences()
    }
}
