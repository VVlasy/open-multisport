package app.openmultisport.android

import app.openmultisport.android.ui.PermissionsIntro
import app.openmultisport.android.ui.PlacesMap
import androidx.compose.material.icons.filled.Map
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.fadeOut
import androidx.compose.animation.fadeIn
import androidx.compose.animation.AnimatedVisibility
import app.openmultisport.android.ui.STACK_PEEK
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.background
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.Stroke
import app.openmultisport.android.ui.MaxFitnessBrand
import app.openmultisport.android.ui.MultisportBrand
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.draw.drawBehind
import androidx.compose.animation.core.Animatable
import androidx.compose.runtime.key
import androidx.compose.animation.core.spring
import app.openmultisport.android.cards.DefaultCard
import app.openmultisport.android.cards.CardOrigin
import app.openmultisport.android.cards.CardTypes
import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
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
import androidx.compose.material3.MaterialTheme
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
import app.openmultisport.link.Localization
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.flow.first
import app.openmultisport.android.ui.rememberWalletTiles
import app.openmultisport.android.ui.pageAlpha
import app.openmultisport.android.ui.LocalReportCardAnchor
import app.openmultisport.android.ui.LocalCardLanded
import app.openmultisport.android.ui.CardAnchorFrame
import app.openmultisport.android.ui.FlyingCard
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.CompositionLocalProvider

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

/** In the order they were added, not the order they show: the selected tab is kept by its place here. */
private enum class Tab { CARDS, ALERTS, SETTINGS, MAP }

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
    // The card's flight (see CardFlight): from the tile it left, to where its
    // page shows it, in window coordinates. `flight` is how far along it is -
    // 0 in the stack, 1 on the page - and `landed` that the page's own copy
    // has taken over from the flying one. The page on screen lags `openCard`
    // on the way back, so the card can fly home before its page goes.
    var flightSource by remember { mutableStateOf(Rect.Zero) }
    var flightTarget by remember { mutableStateOf(CardAnchorFrame.None) }
    var cardsArea by remember { mutableStateOf(Rect.Zero) }
    val tileBounds = remember { mutableMapOf<String, Rect>() }
    var shownCard by remember { mutableStateOf<String?>(null) }
    var landed by remember { mutableStateOf(true) }
    // Bumped on every open, so a card opened again while it is still on its
    // way back is a fresh screen - one that raises the brightness again.
    var openCount by remember { mutableIntStateOf(0) }
    val flight = remember { Animatable(0f) }
    val accountKey = CardTypes.account(facts.providerChoice).id
    fun tileKey(card: String?) = if (card == OPEN_MEMBERSHIP) accountKey else card
    LaunchedEffect(openCard) {
        val target = openCard
        // Quick, with the slightest settle as the card lands - the Wallet app's.
        val wallet = spring<Float>(dampingRatio = 0.86f, stiffness = 380f)
        if (target != null) {
            openCount++
            shownCard = target
            flightTarget = CardAnchorFrame.None
            if (flightSource == Rect.Zero) {
                // Opened by the app rather than by a tap: no tile to come from.
                flight.snapTo(1f)
                landed = true
            } else {
                landed = false
                flight.snapTo(0f)
                // A frame or two for the page to say where its card goes; a
                // page with no card on it never does, and the card flies anyway.
                withTimeoutOrNull(150) { snapshotFlow { flightTarget }.first { it.rect != Rect.Zero } }
                flight.animateTo(1f, wallet)
                landed = true
            }
        } else if (shownCard != null) {
            // The screen dims as the card starts back, not once it is gone.
            context.findActivity()?.window?.let { ScreenBrightness.restore(it) }
            tileBounds[tileKey(shownCard)]?.takeIf { it != Rect.Zero }?.let { flightSource = it }
            if (flightSource != Rect.Zero && flightTarget.rect != Rect.Zero) {
                landed = false
                flight.animateTo(0f, wallet)
            } else {
                flight.snapTo(0f)
            }
            shownCard = null
            landed = true
            flightSource = Rect.Zero
        }
    }
    var membershipStep by rememberSaveable { mutableStateOf<MembershipStep?>(null) }
    var showAddChooser by rememberSaveable { mutableStateOf(false) }
    var editorChoice by rememberSaveable { mutableStateOf<AddCardChoice?>(null) }

    val otherAccounts by viewModel.otherAccounts.collectAsStateWithLifecycle()
    // The card types with a card in the wallet: the ones whose places the map shows.
    val mapTypes = ProviderChoice.entries.filter { (it == facts.providerChoice && isSignedIn) || it in otherAccounts }
    val hasCards = isSignedIn || otherAccounts.isNotEmpty() || localCards.isNotEmpty()
    // A developer's look at the first screen with the wallet left as it is
    // (see Settings). A card added from it ends the preview.
    val welcomePreview by CoreEnvironment.welcomePreview(context).collectAsStateWithLifecycle()
    val walletCount = (if (isSignedIn) 1 else 0) + otherAccounts.size + localCards.size
    var previewedCount by remember { mutableIntStateOf(walletCount) }
    LaunchedEffect(walletCount) {
        if (walletCount != previewedCount) {
            previewedCount = walletCount
            if (welcomePreview) CoreEnvironment.setWelcomePreview(context, false)
        }
    }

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

    /**
     * Adding an account card of that service: it becomes the account in use -
     * one at a time for now - and its sign-in starts. MultiSport needs a region
     * first (its API paths carry a country), and it is always asked even with
     * one stored: it must match the account, and the picker shows the current
     * one. Max Fitness has no region and goes straight to sign-in.
     */
    fun startMembership(provider: ProviderChoice = facts.providerChoice) {
        viewModel.activate(provider)
        membershipStep = if (provider.needsRegion) MembershipStep.REGION else MembershipStep.SIGN_IN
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
        !hasCards || welcomePreview -> WelcomeScreen(
            onAdd = { showAddChooser = true },
            onOpenSettings = { showSignInSettings = true },
            onBack = if (hasCards) ({ CoreEnvironment.setWelcomePreview(context, false) }) else null,
        )
        else -> Scaffold(
            bottomBar = {
                // The app's bar belongs to the wallet: on a card's page the
                // bottom of the screen is the card's own.
                AnimatedVisibility(
                    visible = !(selectedTab == Tab.CARDS.ordinal && openCard != null),
                    enter = slideInVertically { it } + fadeIn(),
                    exit = slideOutVertically { it } + fadeOut(),
                ) {
                NavigationBar {
                        NavigationBarItem(
                            selected = selectedTab == Tab.CARDS.ordinal,
                            onClick = { if (!facts.isRegisteredElsewhere) selectedTab = Tab.CARDS.ordinal },
                            icon = { Icon(Icons.Default.CreditCard, contentDescription = null) },
                            label = { Text(stringResource(R.string.tab_card)) },
                        )
                        // Every added card's places on one map, when a card
                        // here has places to show.
                        if (mapTypes.isNotEmpty()) {
                            NavigationBarItem(
                                selected = selectedTab == Tab.MAP.ordinal,
                                onClick = { if (!facts.isRegisteredElsewhere) selectedTab = Tab.MAP.ordinal },
                                icon = { Icon(Icons.Default.Map, contentDescription = null) },
                                label = { Text(stringResource(R.string.tab_map)) },
                            )
                        }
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
                }
            },
        ) { padding ->
            // A card's page runs to the bottom of the screen: the app's bar
            // is not there, and the room it left would show the window
            // behind the page.
            val cardOpen = selectedTab == Tab.CARDS.ordinal && openCard != null
            val content = Modifier.padding(
                top = padding.calculateTopPadding(),
                bottom = if (cardOpen) 0.dp else padding.calculateBottomPadding(),
            )
            when (Tab.entries[selectedTab]) {
                // Opening a card is the Wallet app's: the card leaves its
                // place in the stack and flies to where its page shows the
                // card, the page comes up around it and the other cards slide down off
                // the screen. Closing flies it back into its slot as the page
                // goes and the others come back up. See CardFlight.
                Tab.CARDS -> Box(content.onGloballyPositioned { cardsArea = it.boundsInWindow() }) {
                    val tiles = rememberWalletTiles(viewModel)
                    WalletScreen(
                        viewModel,
                        onOpen = { key, bounds ->
                            flightSource = bounds
                            // Another account's card becomes the live account as it opens.
                            val provider = (CardTypes.byId(key)?.origin as? CardOrigin.Account)?.provider
                            if (provider != null) viewModel.activate(provider)
                            openCard = if (provider != null) OPEN_MEMBERSHIP else key
                        },
                        onAdd = { showAddChooser = true },
                        openKey = tileKey(shownCard),
                        openProgress = { flight.value },
                        onTileBounds = { key, bounds -> tileBounds[key] = bounds },
                    )
                    val shown = shownCard
                    val localShown = shown?.takeIf { it != OPEN_MEMBERSHIP }?.let { id -> localCards.firstOrNull { it.id == id } }
                    if (shown != null && (localShown != null || (shown == OPEN_MEMBERSHIP && isSignedIn))) key(openCount) {
                        CompositionLocalProvider(
                            LocalCardLanded provides landed,
                            LocalReportCardAnchor provides { flightTarget = it },
                        ) {
                            // A card type may wear its service's colour: its page
                            // then stands on that, up under the status bar too, and
                            // draws its own way back. See MultisportCardBody.
                            val brand = if (localShown != null) null else when (facts.providerChoice) {
                                ProviderChoice.MULTISPORT -> MultisportBrand.blue
                                ProviderChoice.MAXFITNESS -> MaxFitnessBrand.black
                            }
                            val ground = brand ?: MaterialTheme.colorScheme.background
                            val statusBar = padding.calculateTopPadding()
                            Box(
                                Modifier
                                    .fillMaxSize()
                                    .graphicsLayer {
                                        alpha = pageAlpha(flight.value)
                                        // No offscreen layer for a branded page: one
                                        // would clip the colour drawn above the page.
                                        if (brand != null) compositingStrategy = CompositingStrategy.ModulateAlpha
                                    }
                                    .drawBehind {
                                        val above = if (brand != null) statusBar.toPx() else 0f
                                        drawRect(ground, topLeft = Offset(0f, -above), size = Size(size.width, size.height + above))
                                        // MultiSport's ground carries thin arcs of
                                        // large circles, fixed to the screen.
                                        if (brand == MultisportBrand.blue) {
                                            val full = size.height + above
                                            clipRect(0f, -above, size.width, size.height) {
                                                MultisportBrand.arcs.forEach { arc ->
                                                    drawCircle(
                                                        color = Color.White.copy(alpha = arc[3]),
                                                        radius = size.width * arc[2] / 2,
                                                        center = Offset(size.width * arc[0], -above + full * arc[1]),
                                                        style = Stroke(2.dp.toPx()),
                                                    )
                                                }
                                            }
                                        }
                                    },
                            ) {
                                if (localShown != null) {
                                    LocalCardScreen(viewModel, localShown, onBack = { openCard = null })
                                } else if (brand != null) {
                                    CardScreen(viewModel, onBack = { openCard = null })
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
                    val flying = tiles.firstOrNull { it.key == tileKey(shown) }
                    if (shown != null && !landed && flying != null) {
                        FlyingCard(
                            flying,
                            from = flightSource,
                            to = flightTarget,
                            area = cardsArea,
                            // The card next down the fan lies over this one at
                            // home; the flying card is cut at its edge.
                            nextCardTopAtHome = if (tiles.lastOrNull()?.key == flying.key) null
                                else flightSource.top + with(LocalDensity.current) { STACK_PEEK.toPx() },
                            awayDistance = with(LocalDensity.current) { LocalConfiguration.current.screenHeightDp.dp.toPx() },
                            progress = { flight.value },
                        )
                    }
                }
                Tab.MAP -> Box(content) { PlacesMap(mapTypes) }
                Tab.ALERTS -> Box(content) { if (isSignedIn) NotificationsScreen(viewModel) }
                Tab.SETTINGS -> Box(content) { SettingsScreen(viewModel, onAddMembership = { startMembership(it) }) }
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
                startMembership(it)
            })
        }
    }

    // Once, when there is a card to make smarter: what the app would like to
    // be allowed, and why. Not over a sign-in or another sheet.
    val introDone by CoreEnvironment.permissionsIntroDone(context).collectAsStateWithLifecycle()
    if (!introDone && hasCards && !welcomePreview && membershipStep == null && !showAddChooser && editorChoice == null &&
        !showSignInSettings && !facts.isRegisteredElsewhere && !CoreEnvironment.isReviewMode(context)
    ) {
        PermissionsIntro(onDone = { CoreEnvironment.setPermissionsIntroDone(context, true) })
    }

    if (showAddChooser) {
        AddCardChooser(
            types = CardTypes.ADDABLE,
            isInWallet = { type ->
                (isSignedIn && type == CardTypes.account(facts.providerChoice)) ||
                    otherAccounts.keys.any { CardTypes.account(it) == type }
            },
            onChooseAccount = { provider ->
                showAddChooser = false
                startMembership(provider)
            },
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
