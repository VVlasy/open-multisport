package app.openmultisport.android.ui

import androidx.compose.foundation.clickable
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.material3.Surface
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.material.icons.filled.QrCode2
import androidx.compose.material.icons.filled.Map
import app.openmultisport.android.cards.DefaultCard
import androidx.compose.material3.IconButton
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material.icons.filled.Star
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.Dialog
import app.openmultisport.android.cards.CardTypes
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.PersonOff
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.CoreEnvironment
import app.openmultisport.android.ProviderChoice
import app.openmultisport.android.LoginDeviceMode
import app.openmultisport.android.R
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.model.UsageSummary

/** How much room the check-in code takes. Whatever stands in for it uses the same. */
private val codeSlotHeight = 260.dp

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CardScreen(
    viewModel: CardViewModel,
    /** Back to the wallet, for a page that draws its own bar. Null when the host keeps the way back. */
    onBack: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val code by viewModel.code.collectAsStateWithLifecycle()
    val status by viewModel.status.collectAsStateWithLifecycle()
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val lastUpdated by viewModel.lastUpdatedMillis.collectAsStateWithLifecycle()
    val nextRefreshAt by viewModel.nextCodeRefreshAtMillis.collectAsStateWithLifecycle()
    val avatarRevision by viewModel.avatarRevision.collectAsStateWithLifecycle()
    val photoAwaitingApproval by viewModel.memberPhotoAwaitingApproval.collectAsStateWithLifecycle()
    val failedVisit by viewModel.failedVisit.collectAsStateWithLifecycle()

    var showElsewhereSheet by remember { mutableStateOf(false) }
    var showCardSetup by remember { mutableStateOf(false) }
    var showPhotoChange by remember { mutableStateOf(false) }
    var showCardSettings by remember { mutableStateOf(false) }
    var isRefreshing by remember { mutableStateOf(false) }

    // A dim screen is the most common reason a reader will not scan - but it
    // is the user's screen, so it is their call. Restored on the way out, and
    // the moment after a reader has seen the code is when the photo status can
    // legitimately flip, so that is re-read here too.
    val fullBrightness = CoreEnvironment.cardFullBrightness(context)
    DisposableEffect(fullBrightness) {
        val window = context.findActivity()?.window
        val token = if (fullBrightness && window != null) ScreenBrightness.raise(window) else null
        onDispose {
            if (token != null && window != null) ScreenBrightness.restore(window, raisedBy = token)
            viewModel.refreshPhotoStatusIfUnresolved()
        }
    }

    // Polls only while this screen is in front and the app is resumed, the
    // way the official app's loop runs only while its code page is open.
    LifecycleResumeEffect(Unit) {
        viewModel.startFailedVisitPolling()
        onPauseOrDispose { viewModel.stopFailedVisitPolling() }
    }

    failedVisit?.let { refused ->
        // A dialog over the code, not instead of it: the official app swaps
        // its QR for a red box, but a code that is gone cannot be tried again
        // at the desk while the reason is read.
        AlertDialog(
            onDismissRequest = viewModel::dismissFailedVisit,
            confirmButton = {
                TextButton(onClick = viewModel::dismissFailedVisit) { Text(stringResource(R.string.common_ok)) }
            },
            title = { Text(refused.title.ifBlank { stringResource(R.string.failed_visit_title_fallback) }) },
            text = { Text(refused.content) },
        )
    }

    // Shown on arrival at the state, and on returning to a screen that is
    // still in it - but only once, so switching tabs is not a nag.
    fun announceElsewhereIfNeeded() {
        if (facts.isRegisteredElsewhere && !viewModel.hasAnnouncedElsewhere) {
            viewModel.hasAnnouncedElsewhere = true
            showElsewhereSheet = true
        }
    }

    // Opens setup when the card is on no device at all: a signed-in account
    // with nothing registered has exactly one useful next action.
    fun offerSetupIfNeeded() {
        if (facts.isCardUnregistered && !facts.isRegisteredElsewhere && !viewModel.hasOfferedSetup && !showCardSetup) {
            viewModel.hasOfferedSetup = true
            showCardSetup = true
        }
    }

    LaunchedEffect(facts.isRegisteredElsewhere) {
        if (!facts.isRegisteredElsewhere) viewModel.hasAnnouncedElsewhere = false
        announceElsewhereIfNeeded()
    }
    LaunchedEffect(facts.isCardUnregistered) { offerSetupIfNeeded() }
    LaunchedEffect(status) { if (status !is CardViewModel.Status.Loading) isRefreshing = false }

    val content = CardContent(
        snapshot = snapshot,
        code = code,
        facts = facts,
        status = status,
        lastUpdatedMillis = lastUpdated,
        nextRefreshAtMillis = nextRefreshAt,
        avatarRevision = avatarRevision,
        photoAwaitingApproval = photoAwaitingApproval,
    )
    val actions = CardActions(
        onSetUp = { showCardSetup = true },
        onChangePhoto = { showPhotoChange = true },
        onLocalPhoto = viewModel::applyLocalAvatar,
        onOpenSettings = { showCardSettings = true },
        onBack = onBack,
        defaultStar = { tint -> DefaultCardStar(viewModel, CardTypes.account(facts.providerChoice).id, tint) },
    )
    var section by rememberSaveable { mutableStateOf(CardSection.CARD) }
    PullToRefreshBox(
        isRefreshing = isRefreshing,
        onRefresh = { isRefreshing = true; viewModel.load(forceRefresh = true) },
        modifier = Modifier.fillMaxSize(),
    ) {
        // One state machine, a layout per card type: the sheets, the
        // brightness and the polling above are the same whichever page the
        // card draws. See CardTypes' brandColour.
        when (facts.providerChoice) {
            ProviderChoice.MULTISPORT -> MultisportCardBody(content, actions)
            ProviderChoice.MAXFITNESS -> MaxFitnessCardBody(content, actions)
        }
    }
    // The card's places, over the card, and the card's own bar at the bottom
    // of the screen - where the app's bar is on the wallet - to go between
    // the two.
    if (section == CardSection.MAP) {
        // Under the page's own top row, which stays: the way back.
        Box(Modifier.fillMaxSize().padding(top = 64.dp)) { PlacesMap(listOf(facts.providerChoice)) }
    }
    Box(Modifier.fillMaxSize().navigationBarsPadding().padding(bottom = 10.dp), contentAlignment = Alignment.BottomCenter) {
        CardSectionBar(section, onSelect = { section = it })
    }

    if (showElsewhereSheet) {
        CardElsewhereSheet(
            onSetUp = { showElsewhereSheet = false; showCardSetup = true },
            onSignOut = { showElsewhereSheet = false; viewModel.signOut() },
        )
    }
    if (showCardSetup) {
        CardSetupDialog(viewModel) {
            showCardSetup = false
            // Cancelling setup must put the explanation back: the blurred
            // code has no badge and no tap target.
            if (facts.isRegisteredElsewhere) showElsewhereSheet = true
        }
    }
    if (showCardSettings) {
        Dialog(onDismissRequest = { showCardSettings = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            SettingsScreen(viewModel, onClose = { showCardSettings = false }, card = CardTypes.account(facts.providerChoice).id)
        }
    }
    if (showPhotoChange) {
        PhotoChangeDialog(viewModel) { showPhotoChange = false }
    }
}


/** Everything a card layout draws from. The screen gathers it; each look lays it out. */
internal data class CardContent(
    val snapshot: CardSnapshot?,
    val code: RenderedCode?,
    val facts: CardViewModel.Facts,
    val status: CardViewModel.Status,
    val lastUpdatedMillis: Long?,
    val nextRefreshAtMillis: Long?,
    val avatarRevision: Int,
    /** The stored face is a photo the service's staff have yet to approve. */
    val photoAwaitingApproval: Boolean = false,
)

/** What a card layout can ask the screen to do. The sheets themselves stay with the screen. */
internal class CardActions(
    val onSetUp: () -> Unit,
    val onChangePhoto: () -> Unit,
    val onLocalPhoto: (android.graphics.Bitmap) -> Unit,
    /** This card's own page of Settings. */
    val onOpenSettings: () -> Unit,
    /** Back to the wallet, when the layout draws the way back itself. */
    val onBack: (() -> Unit)? = null,
    /** The light default-card star for the page's bar, in the bar's tint. */
    val defaultStar: (@Composable (Color) -> Unit)? = null,
)

/**
 * Stands in for the code whenever the virtual card is not registered to this
 * device. One calm invitation for both ways in: this is the normal state for
 * anyone on a new phone, not a fault to be flagged in red.
 */
@Composable
internal fun SetupPanel(registeredElsewhere: Boolean, onSetUp: () -> Unit) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = codeSlotHeight)
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(16.dp),
    ) {
        Icon(Icons.Default.CreditCard, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(44.dp))
        Text(stringResource(R.string.elsewhere_title), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        Text(
            stringResource(if (registeredElsewhere) R.string.setup_panel_elsewhere else R.string.setup_panel_unregistered),
            style = MaterialTheme.typography.bodySmall,
            color = Tone.secondary,
            textAlign = TextAlign.Center,
        )
        Button(onClick = onSetUp) { Text(stringResource(R.string.setup_on_this_phone)) }
    }
}

/** Sits where the countdown does, so that line does not vanish either. */
@Composable
internal fun SetupLabel(registeredElsewhere: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(Icons.Default.Info, contentDescription = null, tint = Tone.secondary, modifier = Modifier.size(14.dp))
        Text(
            stringResource(if (registeredElsewhere) R.string.setup_label_elsewhere else R.string.setup_label_unregistered),
            style = MaterialTheme.typography.bodySmall,
            color = Tone.secondary,
            textAlign = TextAlign.Center,
        )
    }
}

/**
 * The card, present but not this device's to use. Blurred hard enough that no
 * reader could lock onto it; on releases without a render-effect blur the
 * code is covered instead, which is the same promise kept another way.
 */
@Composable
internal fun Modifier.unusableCode(): Modifier =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) blur(14.dp) else this

@Composable
internal fun UnusableCover() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
        Box(Modifier.fillMaxWidth().heightIn(min = codeSlotHeight).background(MaterialTheme.colorScheme.surface.copy(alpha = 0.94f)))
    }
}

@Composable
internal fun BlurredCode(code: RenderedCode) {
    Box(contentAlignment = Alignment.Center) {
        CheckInCode(code, maxHeight = codeSlotHeight, modifier = Modifier.unusableCode().clip(RoundedCornerShape(12.dp)))
        UnusableCover()
        // Nothing over the blur, and no tap target: the sheet in front of it
        // says everything, and cannot be dismissed.
    }
}

/**
 * Blurred, with the reason on top of it. Unlike the registered-elsewhere blur
 * there is no sheet in front of this one - a rejected photo is not an
 * emergency - so the code has to explain itself where it stands, and carry
 * the way out.
 */
@Composable
internal fun RejectedCode(
    code: RenderedCode,
    loginDeviceMode: LoginDeviceMode,
    onChangePhoto: () -> Unit,
    onLocalPhoto: (android.graphics.Bitmap) -> Unit,
) {
    val picker = rememberPhotoPicker(onPicked = onLocalPhoto, onError = {})
    Box(contentAlignment = Alignment.Center) {
        CheckInCode(code, maxHeight = codeSlotHeight, modifier = Modifier.unusableCode().clip(RoundedCornerShape(12.dp)))
        UnusableCover()
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(9.dp),
            modifier = Modifier
                .padding(horizontal = 14.dp)
                .clip(RoundedCornerShape(16.dp))
                .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.92f))
                .padding(16.dp),
        ) {
            Icon(Icons.Default.PersonOff, contentDescription = null, tint = Tone.red, modifier = Modifier.size(32.dp))
            Text(stringResource(R.string.photo_rejected_overlay_title), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            Text(stringResource(R.string.photo_rejected_overlay_detail), style = MaterialTheme.typography.bodySmall, color = Tone.secondary, textAlign = TextAlign.Center)
            // Copy mode never calls SubmitPhotoChange: the local picture will
            // not clear a server-side rejection, but burning the quota from
            // an impersonated id is worse.
            Button(onClick = { if (loginDeviceMode == LoginDeviceMode.COPY) picker.chooseFromLibrary() else onChangePhoto() }) {
                Text(stringResource(R.string.change_photo))
            }
        }
    }
}

@Composable
fun CountdownLabel(code: RenderedCode, refreshesEverySecond: Boolean, nextRefreshAtMillis: Long?) {
    val secondary = Tone.secondary
    when {
        code.isStale -> IconLine(Icons.Default.Error, stringResource(R.string.code_expired_refresh), Tone.orange)
        // Nothing under a live code: it redraws by itself every few seconds,
        // and a ticking number under it was one more thing to read at a
        // turnstile. The watch dropped it too.
        refreshesEverySecond -> Unit
        code.secondsRemaining != null ->
            IconLine(Icons.Default.Schedule, stringResource(R.string.code_new_in, code.secondsRemaining ?: 0), secondary)
        else -> IconLine(Icons.Default.CheckCircle, stringResource(R.string.code_does_not_expire), secondary)
    }
}

@Composable
private fun IconLine(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, tint: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(14.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = tint)
    }
}

internal data class PhotoNotice(val text: String, val detail: String, val color: Color, val opensPhotoChange: Boolean)

/** Nothing for a verified photo: announcing that nothing is wrong is not worth a box. */
@Composable
internal fun photoNotice(status: PhotoVerificationStatus?, loginDeviceMode: LoginDeviceMode): PhotoNotice? = when (status) {
    PhotoVerificationStatus.UNVERIFIED, PhotoVerificationStatus.REVERIFICATION -> PhotoNotice(
        stringResource(R.string.photo_notice_required),
        stringResource(R.string.photo_notice_required_detail),
        Tone.orange,
        false,
    )
    PhotoVerificationStatus.REJECTED -> PhotoNotice(
        stringResource(R.string.photo_notice_rejected),
        stringResource(R.string.photo_notice_rejected_detail),
        Tone.red,
        loginDeviceMode != LoginDeviceMode.COPY,
    )
    else -> null
}

@Composable
fun statusLabel(status: CardStatus): String = when (status) {
    CardStatus.ACTIVE -> stringResource(R.string.status_active)
    CardStatus.SUSPENDED -> stringResource(R.string.status_suspended)
    CardStatus.EXPIRED -> stringResource(R.string.status_expired)
    CardStatus.UNKNOWN -> stringResource(R.string.status_unknown)
}

@Composable
fun UsageRow(usage: UsageSummary) {
    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(16.dp),
    ) {
        Row(Modifier.fillMaxWidth()) {
            Text(stringResource(R.string.usage_this_period), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold)
            Spacer(Modifier.weight(1f))
            val allowed = usage.visitsAllowed
            Text(
                if (allowed != null) stringResource(R.string.usage_of, usage.visitsUsed, allowed)
                else stringResource(R.string.usage_visits, usage.visitsUsed),
                style = MaterialTheme.typography.bodyMedium,
            )
        }
        val allowed = usage.visitsAllowed
        if (allowed != null && allowed > 0) {
            LinearProgressIndicator(
                progress = { (usage.visitsUsed.toFloat() / allowed.toFloat()).coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

@Composable
fun StatusFooter(status: CardViewModel.Status) {
    when (status) {
        is CardViewModel.Status.Offline -> IconLine(Icons.Default.WifiOff, status.message.ifEmpty { stringResource(R.string.status_no_connection) }, Tone.orange)
        is CardViewModel.Status.Failed -> IconLine(Icons.Default.Error, status.message.ifEmpty { stringResource(R.string.status_could_not_load) }, Tone.red)
        is CardViewModel.Status.Loading -> Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.dp)
        }
        else -> Unit
    }
}

/**
 * A light star in a card's bar: filled on the card that opens first - in the
 * app and on the watch - and faintly outlined on the others. Tapping an
 * outlined one makes its card the default; tapping the filled one sets no
 * default at all. Settings has the same choice as a list.
 */
@Composable
internal fun DefaultCardStar(viewModel: CardViewModel, key: String, tint: Color) {
    val context = LocalContext.current
    val tiles = rememberWalletTiles(viewModel)
    var stored by remember { mutableStateOf(DefaultCard.stored(context)) }
    // With one card there is nothing to choose between.
    if (tiles.size < 2) return
    val isDefault = DefaultCard.resolve(stored, tiles.map { it.key }) == key
    val haptics = LocalHapticFeedback.current
    var confirming by remember { mutableStateOf(false) }
    // Asked first: the choice changes what opens on the phone and the watch
    // from then on, and a star is easy to brush.
    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text(stringResource(if (isDefault) R.string.default_card_remove_title else R.string.default_card_make_title)) },
            text = { Text(stringResource(if (isDefault) R.string.default_card_remove_detail else R.string.default_card_make_detail)) },
            confirmButton = {
                TextButton(onClick = {
                    confirming = false
                    val next = if (isDefault) DefaultCard.NONE else key
                    DefaultCard.set(context, next)
                    stored = next
                    viewModel.link.sendWallet()
                    haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                }) { Text(stringResource(if (isDefault) R.string.default_card_remove else R.string.default_card_make_short)) }
            },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
    IconButton(onClick = { confirming = true }) {
        Icon(
            if (isDefault) Icons.Filled.Star else Icons.Outlined.StarOutline,
            contentDescription = stringResource(if (isDefault) R.string.settings_default_card else R.string.default_card_make),
            tint = tint.copy(alpha = if (isDefault) 1f else 0.55f),
        )
    }
}

/** A card's own views: the card itself, and the map of where it gets you in. */
internal enum class CardSection { CARD, MAP }

/** The bar at the bottom of a card's page: the card's views, side by side. */
@Composable
internal fun CardSectionBar(section: CardSection, onSelect: (CardSection) -> Unit) {
    Surface(
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surfaceContainerHigh.copy(alpha = 0.96f),
        shadowElevation = 6.dp,
    ) {
        Row(Modifier.padding(4.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            @Composable
            fun item(value: CardSection, icon: androidx.compose.ui.graphics.vector.ImageVector, label: Int) {
                val selected = section == value
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(if (selected) MaterialTheme.colorScheme.secondaryContainer else Color.Transparent)
                        .clickable { onSelect(value) }
                        .padding(horizontal = 26.dp, vertical = 7.dp),
                ) {
                    val tint = if (selected) MaterialTheme.colorScheme.onSecondaryContainer else MaterialTheme.colorScheme.onSurfaceVariant
                    Icon(icon, contentDescription = null, tint = tint)
                    Text(stringResource(label), style = MaterialTheme.typography.labelSmall, color = tint)
                }
            }
            item(CardSection.CARD, Icons.Default.QrCode2, R.string.card_tab_card)
            item(CardSection.MAP, Icons.Default.Map, R.string.tab_map)
        }
    }
}
