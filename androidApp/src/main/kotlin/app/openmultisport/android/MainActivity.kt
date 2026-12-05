package app.openmultisport.android

import app.openmultisport.android.ui.zoomFromTile
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.background
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.geometry.Rect
import androidx.compose.animation.core.Animatable
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.runtime.key
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.Spring
import androidx.compose.animation.togetherWith
import androidx.compose.animation.scaleOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.fadeIn
import androidx.compose.animation.AnimatedContent
import app.openmultisport.android.cards.DefaultCard
import app.openmultisport.android.cards.CardTypes
import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Notifications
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import app.openmultisport.android.ui.AddCardChoice
import app.openmultisport.android.ui.AddCardChooser
import app.openmultisport.android.ui.CardScreen
import app.openmultisport.android.ui.LocalCardEditor
import app.openmultisport.android.ui.LocalCardScreen
import app.openmultisport.android.ui.NotificationsScreen
import app.openmultisport.android.ui.OpenMultisportTheme
import app.openmultisport.android.ui.RegionPickerScreen
import app.openmultisport.android.ui.SettingsScreen
import app.openmultisport.android.ui.SignInScreen
import app.openmultisport.android.ui.WalletScreen
import app.openmultisport.android.ui.WelcomeScreen
import app.openmultisport.android.ui.findActivity
import app.openmultisport.android.ui.ScreenBrightness
import app.openmultisport.link.AppLanguage
import app.openmultisport.link.AppTheme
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
            // The system bars follow the look, not the system: the classic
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
        // The SDK's device list goes stale in the background; ask again.
        GarminLink.get(application).refreshDevices()
    }

    override fun onPause() {
        viewModel.suspend()
        super.onPause()
    }
}

private enum class Tab { CARDS, ALERTS, SETTINGS }

/** The steps of adding a membership card: the provider's region, then its sign-in. */
private enum class MembershipStep { REGION, SIGN_IN }

/** The wallet's "open" tile: the membership card, or one of the person's own by id. */
private const val OPEN_MEMBERSHIP = "membership"

/**
 * The root: a wallet of cards, with the membership card's account, alerts
 * and settings around it.
 *
 * Nothing is gated on a sign-in any more. A fresh install opens on an empty
 * wallet and offers to add a card; a provider account is one of the ways to
 * add one, and the region picker and sign-in screen are steps of that way
 * rather than the front door. The alerts tab exists only while there is an
 * account to have alerts from.
 */
@Composable
private fun AppRoot(viewModel: CardViewModel) {
    val context = LocalContext.current
    val isSignedIn by viewModel.isSignedIn.collectAsStateWithLifecycle()
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val unseenCount by viewModel.unseenCount.collectAsStateWithLifecycle()
    val localCards by viewModel.localCards.collectAsStateWithLifecycle()
    var offeredLanguage by remember { mutableStateOf<AppLanguage?>(null) }
    var showSignInSettings by remember { mutableStateOf(false) }
    var selectedTab by rememberSaveable { mutableIntStateOf(Tab.CARDS.ordinal) }
    var openCard by rememberSaveable { mutableStateOf<String?>(null) }
    // The Dock-style zoom: the tile the card came out of, the area it opens
    // into, and how far open it is (1 open, 0 back in the tile). The card on
    // screen lags `openCard` on the way back, so it can shrink before it goes.
    var zoomSource by remember { mutableStateOf(Rect.Zero) }
    var cardsArea by remember { mutableStateOf(Rect.Zero) }
    var shownCard by remember { mutableStateOf<String?>(null) }
    // Bumped on every open, so a card opened again while it is still on its
    // way back is a fresh screen - one that raises the brightness again.
    var openCount by remember { mutableIntStateOf(0) }
    val zoom = remember { Animatable(0f) }
    LaunchedEffect(openCard) {
        val target = openCard
        val dock = spring<Float>(dampingRatio = 1f, stiffness = Spring.StiffnessMediumLow)
        if (target != null) {
            openCount++
            shownCard = target
            // Opened by the app rather than by a tap: no tile to come from.
            if (zoomSource == Rect.Zero) zoom.snapTo(1f) else { zoom.snapTo(0f); zoom.animateTo(1f, dock) }
        } else if (shownCard != null) {
            // The screen dims as the card starts back, not once it is gone.
            context.findActivity()?.window?.let { ScreenBrightness.restore(it) }
            if (zoomSource != Rect.Zero) zoom.animateTo(0f, dock) else zoom.snapTo(0f)
            shownCard = null
            zoomSource = Rect.Zero
        }
    }
    var membershipStep by rememberSaveable { mutableStateOf<MembershipStep?>(null) }
    var showAddChooser by rememberSaveable { mutableStateOf(false) }
    var editorChoice by rememberSaveable { mutableStateOf<AddCardChoice?>(null) }

    val hasCards = isSignedIn || localCards.isNotEmpty()

    // Once per launch the default card opens - the one chosen in Settings,
    // else the first in the wallet. Saved, so a recreation does not reopen it.
    var openedDefault by rememberSaveable { mutableStateOf(false) }
    // A new account lands on its card: that is what signing in was for.
    LaunchedEffect(isSignedIn) {
        if (!openedDefault) {
            openedDefault = true
            val accountId = CardTypes.account(facts.providerChoice).id
            val ids = (if (isSignedIn) listOf(accountId) else emptyList()) + localCards.map { it.id }
            val stored = DefaultCard.stored(context)
            val first = DefaultCard.resolve(stored, ids)
            // With no choice made and no account, the wallet itself greets.
            if (first != null && (isSignedIn || stored == first)) {
                selectedTab = Tab.CARDS.ordinal
                openCard = if (first == accountId) OPEN_MEMBERSHIP else first
            }
            if (isSignedIn) viewModel.refreshUnseenCount()
            return@LaunchedEffect
        }
        if (isSignedIn) {
            membershipStep = null
            selectedTab = Tab.CARDS.ordinal
            openCard = OPEN_MEMBERSHIP
            viewModel.refreshUnseenCount()
        } else if (openCard == OPEN_MEMBERSHIP) {
            openCard = null
        }
    }
    // A card removed from under the screen showing it.
    LaunchedEffect(localCards) {
        val open = openCard
        if (open != null && open != OPEN_MEMBERSHIP && localCards.none { it.id == open }) openCard = null
    }

    BackHandler(enabled = openCard != null && membershipStep == null) { openCard = null }

    fun startMembership() {
        // Always asked, even with a region stored: it is the one setting
        // that has to match the account, and the picker shows the current one.
        membershipStep = MembershipStep.REGION
    }

    when {
        membershipStep == MembershipStep.REGION -> RegionPickerScreen(
            current = CoreEnvironment.region(context),
            onSelect = { code ->
                viewModel.selectRegion(code)
                membershipStep = MembershipStep.SIGN_IN
                // Asked rather than done: somebody with a Czech card and an
                // English phone has chosen English on purpose.
                if (Localization.preference(context) == null) {
                    val regional = Localization.languageForRegion(code)
                    if (regional != null && regional != Localization.effective(context)) offeredLanguage = regional
                }
            },
            onCancel = { membershipStep = null },
        )
        membershipStep == MembershipStep.SIGN_IN -> SignInScreen(
            viewModel,
            onOpenSettings = { showSignInSettings = true },
            onCancel = { membershipStep = null },
        )
        !hasCards -> WelcomeScreen(
            onAdd = { showAddChooser = true },
            onOpenSettings = { showSignInSettings = true },
        )
        else -> Scaffold(
            bottomBar = {
                NavigationBar {
                    NavigationBarItem(
                        selected = selectedTab == Tab.CARDS.ordinal,
                        onClick = { if (!facts.isRegisteredElsewhere) selectedTab = Tab.CARDS.ordinal },
                        icon = { Icon(Icons.Default.CreditCard, contentDescription = null) },
                        label = { Text(stringResource(R.string.tab_card)) },
                    )
                    if (isSignedIn) {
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
                    }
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
                // Opening a card is the Dock's: the card grows out of the very
                // tile that was tapped - from its place and size, corners
                // rounded like the tile's - to the whole screen, and shrinks
                // back into it, fading out as it lands so the tile itself takes
                // over. The wallet underneath sinks back a little and dims while
                // a card is open, and comes forward as the card goes back in.
                Tab.CARDS -> Box(content.onGloballyPositioned { cardsArea = it.boundsInWindow() }) {
                    Box(
                        Modifier.graphicsLayer {
                            val z = zoom.value
                            scaleX = 1f - 0.06f * z
                            scaleY = 1f - 0.06f * z
                            alpha = 1f - 0.6f * z
                        },
                    ) {
                        WalletScreen(
                            viewModel,
                            onOpenMembership = { zoomSource = it; openCard = OPEN_MEMBERSHIP },
                            onOpenLocal = { card, bounds -> zoomSource = bounds; openCard = card.id },
                            onAdd = { showAddChooser = true },
                        )
                    }
                    val shown = shownCard
                    val localShown = shown?.takeIf { it != OPEN_MEMBERSHIP }?.let { id -> localCards.firstOrNull { it.id == id } }
                    if (shown != null && (localShown != null || (shown == OPEN_MEMBERSHIP && isSignedIn))) key(openCount) {
                        Box(
                            Modifier
                                .fillMaxSize()
                                .zoomFromTile(zoomSource, cardsArea, zoom.value)
                                .background(MaterialTheme.colorScheme.background),
                        ) {
                            if (localShown != null) {
                                LocalCardScreen(viewModel, localShown, onBack = { openCard = null })
                            } else {
                                Column {
                                    // The membership card keeps its own masthead; a
                                    // way back to the wallet sits above it.
                                    TextButton(onClick = { openCard = null }, modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp)) {
                                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = null, modifier = Modifier.padding(end = 6.dp))
                                        Text(stringResource(R.string.tab_card))
                                        Spacer(Modifier.weight(1f))
                                    }
                                    CardScreen(viewModel)
                                }
                            }
                        }
                    }
                }
                Tab.ALERTS -> Box(content) { if (isSignedIn) NotificationsScreen(viewModel) }
                Tab.SETTINGS -> Box(content) { SettingsScreen(viewModel, onAddMembership = ::startMembership) }
            }
        }
    }

    if (showSignInSettings) {
        Dialog(
            onDismissRequest = { showSignInSettings = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            SettingsScreen(viewModel, onClose = { showSignInSettings = false }, onAddMembership = {
                showSignInSettings = false
                startMembership()
            })
        }
    }

    if (showAddChooser) {
        AddCardChooser(
            types = CardTypes.addable(ProviderChoice.MULTISPORT),
            // One account at a time: signed in, the account type is in the wallet.
            isInWallet = { it.isAccount && isSignedIn },
            onChoose = { choice ->
                showAddChooser = false
                when (choice) {
                    AddCardChoice.MEMBERSHIP -> startMembership()
                    AddCardChoice.SCAN, AddCardChoice.MANUAL -> editorChoice = choice
                }
            },
            onDismiss = { showAddChooser = false },
        )
    }

    editorChoice?.let { choice ->
        LocalCardEditor(
            viewModel,
            initial = null,
            scanFirst = choice == AddCardChoice.SCAN,
            onClose = { editorChoice = null },
            onSaved = { card ->
                selectedTab = Tab.CARDS.ordinal
                openCard = card.id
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
