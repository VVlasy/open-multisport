package app.openmultisport.wear

import android.content.Context
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.lifecycle.lifecycleScope
import androidx.compose.runtime.CompositionLocalProvider
import androidx.wear.compose.material3.MaterialTheme
import app.openmultisport.link.Appearance
import app.openmultisport.link.Localization
import app.openmultisport.wear.ui.LocalWatchPalette
import app.openmultisport.wear.ui.WatchWalletScreen
import app.openmultisport.wear.ui.watchColorScheme
import app.openmultisport.wear.ui.watchPalette
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch

/**
 * The whole point of the project, on the wrist.
 *
 * No network calls happen here in mirror mode. Everything shown came from the
 * phone, and the code itself is recomputed locally from the clock, so the
 * screen is correct at a turnstile in a basement with no signal.
 */
class WearMainActivity : ComponentActivity() {

    private val model: WatchCardModel by viewModels()

    /** The phone's language, adopted as this watch's own. */
    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(Localization.wrap(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A scanner needs the screen on; the wrist must not go dark mid-scan.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // The phone's look, adopted the way its language is. Read once per
        // Activity: a change rebuilds it, below.
        val theme = Appearance.theme(this)
        setContent {
            CompositionLocalProvider(LocalWatchPalette provides watchPalette(theme)) {
                MaterialTheme(colorScheme = watchColorScheme(theme)) {
                    WatchWalletScreen(model)
                }
            }
        }
        // A language or a look arriving from the phone rebuilds the screen to wear it.
        lifecycleScope.launch {
            merge(WearState.languageRevision.drop(1), WearState.themeRevision.drop(1)).collect { recreate() }
        }
    }

    override fun onResume() {
        super.onResume()
        model.resume()
    }

    override fun onPause() {
        model.suspend()
        super.onPause()
    }
}
