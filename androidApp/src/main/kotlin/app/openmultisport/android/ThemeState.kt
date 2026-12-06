package app.openmultisport.android

import android.content.Context
import app.openmultisport.link.AppTheme
import app.openmultisport.link.Appearance
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * The app's look, as something a running screen can watch.
 *
 * It used to be a developer's choice in Settings - the app's own look, or a
 * "classic" one drawn the way MultiSport's app is. It is no longer offered:
 * a card's page wears its own service's colours instead. So this only puts a
 * phone left on the old choice back on the app's own look, and tells its
 * watch so.
 */
object ThemeState {

    private val _theme = MutableStateFlow(AppTheme.default)
    val theme: StateFlow<AppTheme> = _theme.asStateFlow()

    /** Called once, before the first frame. */
    fun load(context: Context) {
        if (Appearance.theme(context) != AppTheme.default) {
            Appearance.setTheme(context, AppTheme.default)
            WearLink.get(context).sendPreferences()
        }
        _theme.value = AppTheme.default
    }
}
