package app.openmultisport.android

import android.content.Context
import app.openmultisport.core.sync.WatchKind
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Which watch the member uses with this phone: a Wear OS watch or a Garmin.
 *
 * Chosen once, on the Card screen's first card, and changeable in Settings.
 * Nothing Garmin starts before the choice is made - the same rule as on
 * iOS, where starting the Connect IQ SDK is what asks for Bluetooth; here
 * the SDK only binds to Garmin Connect, but the two apps behave alike. Null
 * until chosen; a phone whose Garmin link remembers a watch holding the
 * card counts as having chosen Garmin.
 */
object WatchChoice {

    enum class Kind(val watchKind: WatchKind) {
        WEAR(WatchKind.WEAR),
        GARMIN(WatchKind.GARMIN),
    }

    private const val PREFS = "open_multisport_watch"
    private const val KEY = "choice"

    private val _current = MutableStateFlow<Kind?>(null)
    val current: StateFlow<Kind?> = _current.asStateFlow()

    /**
     * Reads the stored choice, once, at app start - the stored choice and
     * nothing else: a Garmin the link remembers is not a Garmin chosen, or
     * Settings and the sheet would keep calling it the watch after the card
     * came back.
     */
    fun load(context: Context) {
        val stored = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
        _current.value = stored?.let { name -> Kind.entries.firstOrNull { it.name == name } }
    }

    fun set(context: Context, kind: Kind?) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, kind?.name).apply()
        _current.value = kind
    }
}
