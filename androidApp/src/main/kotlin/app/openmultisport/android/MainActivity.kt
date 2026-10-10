package app.openmultisport.android

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.QrCode
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import app.openmultisport.android.ui.CardScreen
import app.openmultisport.android.ui.NotificationsScreen
import app.openmultisport.android.ui.OpenMultisportTheme
import app.openmultisport.android.ui.RegionPickerScreen
import app.openmultisport.android.ui.SettingsScreen
import app.openmultisport.android.ui.SignInScreen
import app.openmultisport.android.ui.findActivity
import app.openmultisport.link.AppLanguage
import app.openmultisport.link.Localization
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {

    private val viewModel: CardViewModel by viewModels()

    /** The chosen language reaches every resource lookup through the base context. */
    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(Localization.wrap(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        WearLink.get(this).activate()
        setContent {
            OpenMultisportTheme {
                AppRoot(viewModel)
            }
        }
    }

    override fun onResume() {
        super.onResume()
        // The Garmin link, made afresh: the SDK's list goes stale in the background.
        GarminLink.get(application).refreshDevices()
        viewModel.resume()
        viewModel.load()
        lifecycleScope.launch { WearLink.get(this@MainActivity).refreshWatchFacts() }
    }

    override fun onPause() {
        viewModel.suspend()
        super.onPause()
    }
}

private enum class Tab { CARD, ALERTS, SETTINGS }

@Composable
private fun AppRoot(viewModel: CardViewModel) {
    val context = LocalContext.current
    val isSignedIn by viewModel.isSignedIn.collectAsStateWithLifecycle()
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val unseenCount by viewModel.unseenCount.collectAsStateWithLifecycle()
    var needsRegion by remember { mutableStateOf(!CoreEnvironment.hasSelectedRegion(context)) }
    var offeredLanguage by remember { mutableStateOf<AppLanguage?>(null) }
    var showSignInSettings by remember { mutableStateOf(false) }
    var selectedTab by rememberSaveable { mutableIntStateOf(Tab.CARD.ordinal) }

    // A new session starts on the card: resuming "wherever I was when I
    // signed out" landed a fresh sign-in on Settings rather than on the one
    // screen the app exists for.
    LaunchedEffect(isSignedIn) {
        if (isSignedIn) {
            selectedTab = Tab.CARD.ordinal
            viewModel.refreshUnseenCount()
        }
    }

    when {
        // First launch: choose a region before anything else. Picking one
        // selects the MultiSport backend for that country.
        needsRegion -> RegionPickerScreen(current = null, onSelect = { code ->
            viewModel.selectRegion(code)
            needsRegion = false
            // Asked rather than done: somebody with a Czech card and an English
            // phone has chosen English on purpose.
            if (Localization.preference(context) == null) {
                val regional = Localization.languageForRegion(code)
                if (regional != null && regional != Localization.effective(context)) offeredLanguage = regional
            }
        })
        !isSignedIn -> SignInScreen(viewModel, onOpenSettings = { showSignInSettings = true })
        else -> Scaffold(
            bottomBar = {
                NavigationBar {
                    NavigationBarItem(
                        selected = selectedTab == Tab.CARD.ordinal,
                        onClick = { if (!facts.isRegisteredElsewhere) selectedTab = Tab.CARD.ordinal },
                        icon = { Icon(Icons.Default.QrCode, contentDescription = null) },
                        label = { Text(stringResource(R.string.tab_card)) },
                    )
                    NavigationBarItem(
                        selected = selectedTab == Tab.ALERTS.ordinal,
                        // Refuses tab changes while the card belongs to another
                        // phone: that state has an undismissable sheet over it,
                        // and letting the tabs work would just offer a way
                        // around a question the app means you to answer.
                        onClick = { if (!facts.isRegisteredElsewhere) selectedTab = Tab.ALERTS.ordinal },
                        icon = {
                            BadgedBox(badge = { if (unseenCount > 0) Badge { Text(unseenCount.toString()) } }) {
                                Icon(Icons.Default.Notifications, contentDescription = null)
                            }
                        },
                        label = { Text(stringResource(R.string.tab_alerts)) },
                    )
                    NavigationBarItem(
                        selected = selectedTab == Tab.SETTINGS.ordinal,
                        onClick = { if (!facts.isRegisteredElsewhere) selectedTab = Tab.SETTINGS.ordinal },
                        icon = { Icon(Icons.Default.Settings, contentDescription = null) },
                        label = { Text(stringResource(R.string.tab_settings)) },
                    )
                }
            },
        ) { padding ->
            val content = Modifier.padding(padding)
            when (Tab.entries[selectedTab]) {
                Tab.CARD -> androidx.compose.foundation.layout.Box(content) { CardScreen(viewModel) }
                Tab.ALERTS -> androidx.compose.foundation.layout.Box(content) { NotificationsScreen(viewModel) }
                Tab.SETTINGS -> androidx.compose.foundation.layout.Box(content) { SettingsScreen(viewModel) }
            }
        }
    }

    if (showSignInSettings) {
        Dialog(
            onDismissRequest = { showSignInSettings = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            SettingsScreen(viewModel, onClose = { showSignInSettings = false })
        }
    }

    offeredLanguage?.let { offered ->
        AlertDialog(
            onDismissRequest = { offeredLanguage = null },
            title = { Text(offered.endonym) },
            text = { Text(stringResource(R.string.language_offer_detail)) },
            confirmButton = {
                TextButton(onClick = {
                    offeredLanguage = null
                    Localization.setPreference(context, offered.code)
                    context.findActivity()?.recreate()
                }) { Text(stringResource(R.string.language_offer_switch)) }
            },
            dismissButton = {
                TextButton(onClick = { offeredLanguage = null }) {
                    Text(stringResource(R.string.language_offer_keep, Localization.effective(context).endonym))
                }
            },
        )
    }
}
