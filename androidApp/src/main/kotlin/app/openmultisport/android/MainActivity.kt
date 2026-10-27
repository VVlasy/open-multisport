package app.openmultisport.android

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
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
import app.openmultisport.link.AppTheme
import app.openmultisport.link.Appearance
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
        ThemeState.load(this)
        WearLink.get(this).activate()
        setContent {
            val theme by ThemeState.theme.collectAsStateWithLifecycle()
            // The system bars follow the look, not the system: the MultiSport
            // look is light whatever the phone is set to, and light icons on
            // its white chrome would vanish.
            LaunchedEffect(theme) {
                if (theme == AppTheme.MULTISPORT) {
                    enableEdgeToEdge(
                        statusBarStyle = SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT),
                        navigationBarStyle = SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT),
                    )
                } else {
                    enableEdgeToEdge()
                }
            }
            OpenMultisportTheme(theme) {
                AppRoot(viewModel)
            }
        }
    }

    override fun onResume() {
        super.onResume()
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
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val avatarRevision by viewModel.avatarRevision.collectAsStateWithLifecycle()
    var needsRegion by remember { mutableStateOf(!CoreEnvironment.hasSelectedRegion(context)) }
    var offeredLanguage by remember { mutableStateOf<AppLanguage?>(null) }
    var offeredTheme by remember { mutableStateOf(false) }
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

    // Once per install, the MultiSport look is offered - but only to someone
    // it is for: signed in to a real MultiSport account, with a photo on the
    // card, so what they are shown is the card they know from the official
    // app and not an empty frame. Never to the review account, which is Demo
    // underneath; never after a choice was made in Settings; and the
    // question is recorded as asked whichever way it is answered.
    val photoUrl = snapshot?.card?.photoUrl
    LaunchedEffect(isSignedIn, facts.accountId, facts.providerId, facts.isReviewMode, facts.providerChoice, avatarRevision, photoUrl) {
        if (!isSignedIn || facts.isReviewMode || facts.providerChoice != ProviderChoice.MULTISPORT) return@LaunchedEffect
        if (Appearance.wasOffered(context) || Appearance.hasChoice(context)) return@LaunchedEffect
        val hasPhoto = photoUrl != null ||
            (facts.providerId.isNotEmpty() && AvatarStore.exists(context, facts.providerId, facts.accountId))
        if (!hasPhoto) return@LaunchedEffect
        Appearance.markOffered(context)
        offeredTheme = true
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

    if (offeredTheme) {
        AlertDialog(
            onDismissRequest = { offeredTheme = false },
            title = { Text(stringResource(R.string.theme_offer_title)) },
            text = { Text(stringResource(R.string.theme_offer_detail)) },
            confirmButton = {
                TextButton(onClick = {
                    offeredTheme = false
                    ThemeState.set(context, AppTheme.MULTISPORT)
                }) { Text(stringResource(R.string.theme_offer_switch)) }
            },
            dismissButton = {
                TextButton(onClick = { offeredTheme = false }) { Text(stringResource(R.string.theme_offer_keep)) }
            },
        )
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
                    WearLink.get(context).sendPreferences()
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
