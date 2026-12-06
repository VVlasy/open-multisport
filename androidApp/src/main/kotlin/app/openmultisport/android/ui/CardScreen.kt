package app.openmultisport.android.ui

import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.Dialog
import app.openmultisport.android.cards.CardTypes
import android.os.Build
import android.view.WindowManager
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.PersonOff
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Star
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
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.AvatarStore
import app.openmultisport.android.CachedRemoteImage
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
import app.openmultisport.link.AppTheme
import kotlinx.coroutines.delay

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
    )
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
            // A card type with no page of its own gets the app's plain one.
            else -> OpenCardBody(content, actions)
        }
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
)

/** This project's own look: masthead, the code first, then the card. */
@Composable
private fun OpenCardBody(content: CardContent, actions: CardActions) {
    val snapshot = content.snapshot
    val code = content.code
    val facts = content.facts
    val status = content.status
    val lastUpdated = content.lastUpdatedMillis
    val nextRefreshAt = content.nextRefreshAtMillis
    val avatarRevision = content.avatarRevision
    val showsCardDetails = !facts.needsCardSetup || facts.isRegisteredElsewhere

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        val cardType = CardTypes.account(facts.providerChoice)
        Masthead(title = cardType.name(), type = cardType, onSettings = actions.onOpenSettings)

        val currentSnapshot = snapshot
        if (currentSnapshot != null && (code != null || facts.needsCardSetup)) {
            // The code and its status line are one unit. The slot keeps
            // its height whatever fills it, so withdrawing the code does
            // not drag the card details up the screen.
            Column(verticalArrangement = Arrangement.spacedBy(6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.fillMaxWidth().heightIn(min = codeSlotHeight), contentAlignment = Alignment.Center) {
                    val currentCode = code
                    when {
                        // Registered elsewhere is checked first: there *is*
                        // a code, it just is not this device's to use, so it
                        // is shown blurred rather than replaced.
                        facts.isRegisteredElsewhere && currentCode != null -> BlurredCode(currentCode)
                        facts.needsCardSetup -> SetupPanel(facts.isRegisteredElsewhere, onSetUp = actions.onSetUp)
                        facts.isPhotoRejected && currentCode != null -> RejectedCode(
                            code = currentCode,
                            loginDeviceMode = facts.loginDeviceMode,
                            onChangePhoto = actions.onChangePhoto,
                            onLocalPhoto = actions.onLocalPhoto,
                        )
                        currentCode != null -> CheckInCode(currentCode, maxHeight = codeSlotHeight)
                    }
                }
                val currentCode = code
                when {
                    facts.needsCardSetup -> SetupLabel(facts.isRegisteredElsewhere)
                    // No countdown: the blur says the code is not usable,
                    // and timing its next redraw says the opposite.
                    facts.isPhotoRejected -> Unit
                    currentCode != null -> CountdownLabel(
                        code = currentCode,
                        refreshesEverySecond = facts.isLiveCode,
                        nextRefreshAtMillis = nextRefreshAt,
                    )
                }
            }

            if (showsCardDetails) {
                CardSummary(
                    snapshot = currentSnapshot,
                    providerId = facts.providerId,
                    accountId = facts.accountId,
                    avatarRevision = avatarRevision,
                    loginDeviceMode = facts.loginDeviceMode,
                    onChangePhoto = actions.onChangePhoto,
                )
                currentSnapshot.usage?.let { UsageRow(it) }
            }
        } else {
            EmptyState(
                icon = Icons.Default.CreditCard,
                title = stringResource(R.string.card_none_title),
                description = stringResource(R.string.card_none_detail),
            )
        }

        StatusFooter(status)
        lastUpdated?.let {
            Text(
                stringResource(R.string.card_updated_at, formatTime(it)),
                style = MaterialTheme.typography.labelSmall,
                color = Tone.secondary,
                modifier = Modifier.fillMaxWidth(),
                textAlign = TextAlign.Center,
            )
        }
        Spacer(Modifier.height(8.dp))
    }
}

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

/**
 * The photo, the name, and - when the server has something to say about the
 * photo - what that is, all on one row; then the artwork beside the facts,
 * and tenure as a caption to the whole card.
 */
@Composable
fun CardSummary(
    snapshot: CardSnapshot,
    providerId: String,
    accountId: String?,
    avatarRevision: Int,
    loginDeviceMode: LoginDeviceMode,
    onChangePhoto: () -> Unit,
) {
    val context = LocalContext.current
    val notice = photoNotice(snapshot.photoVerificationStatus, loginDeviceMode)
    val stored = remember(providerId, accountId, avatarRevision) { AvatarStore.load(context, providerId, accountId) }
    val holderName = snapshot.card.holderName ?: snapshot.member?.displayName
    // The portrait row belongs to a service that keeps a member photo - and
    // to any card with a picture or a photo verdict to show. A service with
    // none (Max Fitness) would only ever fill it with the grey stand-in, so
    // its name moves beside the card and the row goes.
    // The card type of the account in use, not the provider's id: the demo
    // backend's provider has an id of its own, and is still this card type.
    val type = remember(providerId) { CardTypes.account(CoreEnvironment.providerChoice(context)) }
    val showsPhoto = type.hasMemberPhoto ||
        snapshot.card.photoUrl != null || snapshot.photoVerificationStatus != null || stored != null

    Column(verticalArrangement = Arrangement.spacedBy(14.dp), modifier = Modifier.fillMaxWidth()) {
        // One shape in every state, tinted or not, so the rest of the screen
        // stays still for the days a photo spends in review.
        if (showsPhoto) Row(
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(20.dp))
                .background(notice?.color?.copy(alpha = 0.12f) ?: Color.Transparent)
                .then(if (notice?.opensPhotoChange == true) Modifier.clickable(onClick = onChangePhoto) else Modifier)
                .padding(12.dp),
        ) {
            Box(contentAlignment = Alignment.BottomEnd) {
                Box(
                    Modifier
                        .size(132.dp)
                        .clip(CircleShape)
                        .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape),
                ) {
                    val photoUrl = snapshot.card.photoUrl
                    val fallback: @Composable () -> Unit = {
                        if (stored != null) {
                            Image(stored.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                        } else {
                            Icon(Icons.Default.AccountCircle, contentDescription = null, tint = Tone.secondary, modifier = Modifier.fillMaxSize())
                        }
                    }
                    if (photoUrl != null) {
                        CachedRemoteImage(photoUrl, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop, placeholder = fallback)
                    } else {
                        fallback()
                    }
                }
                if (snapshot.photoVerificationStatus == PhotoVerificationStatus.VERIFIED) {
                    Icon(
                        Icons.Default.CheckCircle,
                        contentDescription = null,
                        tint = Tone.green,
                        modifier = Modifier.size(34.dp).background(MaterialTheme.colorScheme.surface, CircleShape),
                    )
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                holderName?.let {
                    Text(it, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 2)
                }
                if (notice != null) {
                    Text(notice.text, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, color = notice.color)
                    Text(notice.detail, style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
                }
            }
        }

        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            // Where the wallet's card flies to when it opens.
            Box(Modifier.width(138.dp).height(92.dp).cardAnchor(8.dp).clip(RoundedCornerShape(8.dp))) {
                val art = snapshot.card.imageUrl
                // The service sends no picture; the app may carry one.
                val bundled = type.artRes
                if (art != null) {
                    CachedRemoteImage(art, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop) { CardArtPlaceholder() }
                } else if (bundled != null) {
                    androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(bundled), contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                } else {
                    CardArtPlaceholder()
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                // With no portrait there is no row for the name above, so it
                // heads the facts beside the card instead.
                if (!showsPhoto && holderName != null) {
                    Text(holderName, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 2)
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    snapshot.card.displayNumber?.let {
                        Text(it, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace)
                    }
                    Spacer(Modifier.weight(1f))
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        StatusPill(statusLabel(snapshot.card.status), statusColor(snapshot.card.status))
                        if (snapshot.card.isVirtualOnly == true) StatusPill(stringResource(R.string.card_virtual), Tone.purple)
                        if (snapshot.card.loyaltyEnabled == true) {
                            Icon(Icons.Default.Star, contentDescription = null, tint = Tone.yellow, modifier = Modifier.size(14.dp))
                        }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    snapshot.card.planName?.let {
                        Text(it, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                    }
                    Spacer(Modifier.weight(1f))
                    snapshot.card.validUntilMillis?.let {
                        Text(stringResource(R.string.card_valid_until, formatDate(it)), style = MaterialTheme.typography.labelSmall, color = Tone.secondary)
                    }
                }
            }
        }

        snapshot.card.activatedAtMillis?.let {
            Text(
                stringResource(R.string.card_member_since, formatDate(it)),
                style = MaterialTheme.typography.labelSmall,
                color = Tone.secondary,
                modifier = Modifier.fillMaxWidth(),
                textAlign = TextAlign.Center,
            )
        }
    }
}

/** A neutral card, for when the provider sends no artwork. */
@Composable
internal fun CardArtPlaceholder() {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.linearGradient(
                    listOf(MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.surfaceContainer),
                ),
            ),
    ) {
        Icon(Icons.Default.CreditCard, contentDescription = null, tint = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.5f), modifier = Modifier.size(28.dp))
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
fun statusColor(status: CardStatus): Color = when (status) {
    CardStatus.ACTIVE -> Tone.green
    CardStatus.SUSPENDED -> Tone.orange
    CardStatus.EXPIRED -> Tone.red
    CardStatus.UNKNOWN -> Tone.secondary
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
