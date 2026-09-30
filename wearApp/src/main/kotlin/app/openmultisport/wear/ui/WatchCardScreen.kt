package app.openmultisport.wear.ui

import android.os.Build
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.HelpOutline
import androidx.compose.material.icons.filled.PhonelinkErase
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.Watch
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.wear.compose.material3.AlertDialog
import androidx.wear.compose.material3.AppScaffold
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.CircularProgressIndicator
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.IconButton
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import androidx.wear.compose.material3.TimeText
import androidx.wear.compose.foundation.CurvedAlignment
import androidx.wear.compose.foundation.CurvedDirection
import androidx.wear.compose.foundation.CurvedLayout
import androidx.wear.compose.foundation.CurvedModifier
import androidx.wear.compose.foundation.curvedComposable
import androidx.wear.compose.foundation.curvedRow
import androidx.wear.compose.foundation.padding
import androidx.wear.compose.material3.curvedText
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.render.BarcodeRenderer
import app.openmultisport.wear.R
import app.openmultisport.wear.WatchCardModel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val codeHeight = 150.dp
private val Green = Color(0xFF4CD964)
private val Orange = Color(0xFFFFA33A)
private val Red = Color(0xFFFF6B5F)
private val Yellow = Color(0xFFFFD60A)
private val Secondary = Color(0xFFB0B0B0)
private val Tertiary = Color(0xFF7A7A7A)

/** The whole point of the project: the check-in code, on the wrist, in one tap. */
@Composable
fun WatchCardScreen(model: WatchCardModel) {
    val state by model.state.collectAsStateWithLifecycle()
    val scrollState = rememberScrollState()
    var showUnavailable by remember { mutableStateOf(false) }

    // Every unavailable reason wears the same clothes - banner, blurred code,
    // one sheet - announced once per arrival at the state, and re-announced
    // when a revoke changes what it should say. A sheet explaining why there
    // is no code must not outlive the reason.
    fun announceIfNeeded() {
        if (state.code != null && !state.canShowCode && !model.hasAnnouncedUnavailable) {
            model.hasAnnouncedUnavailable = true
            showUnavailable = true
        }
    }
    LaunchedEffect(state.canShowCode) {
        if (state.canShowCode) showUnavailable = false else announceIfNeeded()
    }
    LaunchedEffect(state.isRevoked) {
        if (state.isRevoked) {
            model.hasAnnouncedUnavailable = false
            announceIfNeeded()
        }
    }

    val scope = rememberCoroutineScope()
    val configuration = LocalConfiguration.current
    // On a round screen the status line is drawn along the bottom edge, the
    // way the system draws the time along the top: a straight line down
    // there runs into the bezel and loses its last word. Square screens keep
    // the row under the code.
    val round = configuration.isScreenRound
    AppScaffold(timeText = { TimeText() }) {
        ScreenScaffold(scrollState = scrollState) { padding ->
            Box(
                Modifier
                    .fillMaxSize()
                    // Tap the upper two thirds of the screen for the code, the
                    // lower third for the photo. A crown-scroll on a wrist is
                    // fiddly when someone is waiting at a desk; a tap is not.
                    // The zone is the *screen*, not the scrolled content, and
                    // the buttons underneath still win: they consume their taps.
                    .pointerInput(Unit) {
                        detectTapGestures { offset ->
                            val wantsTop = offset.y < size.height * 2f / 3f
                            scope.launch {
                                scrollState.animateScrollTo(if (wantsTop) 0 else scrollState.maxValue)
                            }
                        }
                    },
            ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(scrollState)
                    .padding(padding)
                    .padding(horizontal = 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                val code = state.code
                if (code != null) {
                    // The card is here either way - what changes is whether this
                    // watch may use it. Unavailable states blur the code and say
                    // why above it, rather than replacing the screen.
                    if (!state.canShowCode) UnavailableBanner(state)

                    Box(Modifier.fillMaxWidth().heightIn(min = codeHeight), contentAlignment = Alignment.Center) {
                        when {
                            state.isConfirmingPhone -> CheckingView()
                            state.canShowCode -> WearCode(code)
                            // No blurred code here: a blur reads as "almost
                            // usable", and with the phone gone the mirror has
                            // nothing to almost show.
                            state.isPhoneAwayState -> PhoneAwayView()
                            else -> BlurredCode(code, serious = state.unavailableIsSerious) { showUnavailable = true }
                        }
                    }

                    // One quiet line; withheld when the code is blurred, and
                    // drawn on the arc instead when the screen is round - with
                    // its slot kept, so the profile does not climb up under it.
                    if (state.canShowCode) {
                        if (round) Spacer(Modifier.height(26.dp)) else StatusLine(state, code)
                    }

                    Profile(state)

                    state.snapshot?.usage?.let { usage ->
                        val remaining = usage.visitsRemaining
                        Text(
                            if (remaining != null) stringResource(R.string.watch_left_this_period, remaining)
                            else stringResource(R.string.watch_visits, usage.visitsUsed),
                            fontSize = 11.sp,
                            color = Secondary,
                        )
                    }

                    state.photoWarning?.let { warning ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.padding(top = 2.dp)) {
                            Icon(Icons.Default.Warning, contentDescription = null, tint = Orange, modifier = Modifier.size(12.dp))
                            Text(
                                stringResource(
                                    if (warning == WatchCardModel.PhotoWarning.REJECTED) R.string.watch_photo_rejected_warning
                                    else R.string.watch_photo_pending_warning,
                                ),
                                fontSize = 11.sp,
                                color = Orange,
                                textAlign = TextAlign.Center,
                            )
                        }
                    }
                } else {
                    NoCardView(state, onRetry = model::refresh)
                }
                // Room under the last row for the arc, so the face page can
                // scroll clear of it.
                Spacer(Modifier.height(if (round) 22.dp else 12.dp))
            }

            val code = state.code
            if (round && code != null && state.canShowCode) {
                CurvedStatusLine(state, code, modifier = Modifier.fillMaxSize())
            }

            // Beside the clock, in the strip the system puts controls in, and
            // out of the layout entirely. As a row above the code it pushed
            // the code down the screen, and module size is what decides
            // whether a reader locks on at arm's length. Placed a fifth of the
            // way in so it clears the round bezel below the time.
            RefreshButton(
                isRefreshing = state.isRefreshing,
                onClick = model::refresh,
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(start = configuration.screenWidthDp.dp * 0.2f, top = configuration.screenHeightDp.dp * 0.02f),
            )
            }
        }
    }

    UnavailableDialog(state, visible = showUnavailable) { showUnavailable = false }
}

/** Spun from the press, not from the model's flag: the feedback is for the tap. */
@Composable
private fun RefreshButton(isRefreshing: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "refresh")
    val angle by transition.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(WatchCardModel.MINIMUM_SPIN_MILLIS.toInt(), easing = LinearEasing), RepeatMode.Restart),
        label = "angle",
    )
    IconButton(onClick = onClick, modifier = modifier.size(32.dp)) {
        Icon(
            Icons.Default.Refresh,
            contentDescription = stringResource(R.string.watch_refresh),
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(16.dp).rotate(if (isRefreshing) angle else 0f),
        )
    }
}

@Composable
private fun WearCode(code: RenderedCode) {
    val linear = BarcodeRenderer.isLinear(code.symbology)
    val bitmap = remember(code.payload, code.symbology) {
        BarcodeRenderer.bitmap(code, if (linear) 400 else 300, if (linear) 160 else 300)
    }
    if (bitmap != null) {
        // As large as the screen will take: module size is what decides
        // whether a reader locks on at arm's length. A round screen gives up
        // a twentieth of that so the status arc below has a band of its own
        // and never grazes the code's corners.
        val round = LocalConfiguration.current.isScreenRound
        Image(
            bitmap = bitmap.asImageBitmap(),
            contentDescription = stringResource(R.string.code_description),
            filterQuality = FilterQuality.None,
            modifier = Modifier
                .fillMaxWidth(if (linear) 0.95f else if (round) 0.74f else 0.78f)
                .heightIn(max = codeHeight)
                .clip(RoundedCornerShape(6.dp))
                .background(Color.White)
                .padding(4.dp),
        )
    } else {
        Text(code.payload, fontFamily = FontFamily.Monospace, fontSize = 14.sp, textAlign = TextAlign.Center)
    }
}

/**
 * The card, present but not this watch's to use. Blurred past anything a
 * reader could lock onto; covered instead on releases without a blur.
 */
@Composable
private fun BlurredCode(code: RenderedCode, serious: Boolean, onTap: () -> Unit) {
    Box(contentAlignment = Alignment.Center, modifier = Modifier.clickable(onClick = onTap)) {
        Box(Modifier.then(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Modifier.blur(10.dp) else Modifier)) {
            WearCode(code)
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            Box(Modifier.fillMaxWidth(0.78f).height(codeHeight).background(MaterialTheme.colorScheme.background.copy(alpha = 0.94f)))
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(40.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)),
        ) {
            Icon(
                if (serious) Icons.Default.Warning else Icons.Default.Smartphone,
                contentDescription = null,
                tint = if (serious) Red else Yellow,
                modifier = Modifier.size(20.dp),
            )
        }
    }
}

/** The settled "phone is gone" slot: same footprint as the code, calm glyph, no blur. */
@Composable
private fun PhoneAwayView() {
    Box(Modifier.fillMaxWidth().height(codeHeight), contentAlignment = Alignment.Center) {
        Icon(Icons.Default.PhonelinkErase, contentDescription = null, tint = Secondary, modifier = Modifier.size(40.dp))
    }
}

/** Stands in for the code while the watch is still deciding whether the phone is around. */
@Composable
private fun CheckingView() {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        modifier = Modifier.fillMaxWidth().height(codeHeight),
    ) {
        CircularProgressIndicator(modifier = Modifier.size(28.dp))
        Text(stringResource(R.string.watch_looking_for_phone), fontSize = 11.sp, color = Secondary, textAlign = TextAlign.Center)
    }
}

/** Yellow, not red, for a phone that is merely elsewhere: nothing has been taken away. */
@Composable
private fun UnavailableBanner(state: WatchCardModel.UiState) {
    val serious = state.unavailableIsSerious
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.padding(top = 2.dp)) {
        Icon(
            if (serious) Icons.Default.Warning else Icons.Default.Smartphone,
            contentDescription = null,
            tint = if (serious) Red else Yellow,
            modifier = Modifier.size(12.dp),
        )
        // Only as wide as its words, so a two-line title keeps the icon
        // beside it rather than parked at the far edge of the row.
        Text(
            stringResource(unavailableTitle(state.unavailable)),
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            color = if (serious) Red else Yellow,
            textAlign = TextAlign.Center,
            modifier = Modifier.weight(1f, fill = false),
        )
    }
}

@Composable
private fun StatusLine(state: WatchCardModel.UiState, code: RenderedCode) {
    when {
        code.isStale -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(Icons.Default.Error, contentDescription = null, tint = Orange, modifier = Modifier.size(11.dp))
            Text(stringResource(R.string.watch_expired), fontSize = 11.sp, color = Orange)
        }
        state.isLiveCode -> {
            // Only this row ticks each second; the code keeps its own cadence.
            var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
            LaunchedEffect(Unit) {
                while (true) {
                    now = System.currentTimeMillis()
                    delay(1_000)
                }
            }
            val remaining = state.nextCodeRefreshAtMillis?.let { ((it - now + 999) / 1_000).coerceAtLeast(0) } ?: 0
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Icon(Icons.Default.Refresh, contentDescription = null, tint = Tertiary, modifier = Modifier.size(11.dp))
                Text(stringResource(R.string.watch_seconds, remaining), fontSize = 11.sp, color = Tertiary)
                Box(Modifier.size(4.dp).clip(CircleShape).background(Tertiary))
                Icon(if (state.isTransferred) Icons.Default.Watch else Icons.Default.Smartphone, contentDescription = null, tint = Tertiary, modifier = Modifier.size(11.dp))
                Text(
                    stringResource(if (state.isTransferred) R.string.watch_card_on_this_watch else R.string.watch_card_on_phone),
                    fontSize = 11.sp,
                    color = Tertiary,
                )
            }
        }
        code.secondsRemaining != null -> Text(stringResource(R.string.watch_seconds, code.secondsRemaining ?: 0), fontSize = 11.sp, color = Tertiary)
    }
}

/**
 * [StatusLine] bent along the bottom of a round screen. Anchor 90 is the
 * bottom; the reversed direction keeps the glyphs upright and the words
 * reading left to right there. Strings and the ticking clock are resolved
 * up here, outside the curved scope, which is not composable.
 */
@Composable
private fun CurvedStatusLine(state: WatchCardModel.UiState, code: RenderedCode, modifier: Modifier = Modifier) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    if (state.isLiveCode) {
        LaunchedEffect(Unit) {
            while (true) {
                now = System.currentTimeMillis()
                delay(1_000)
            }
        }
    }
    val remaining = state.nextCodeRefreshAtMillis?.let { ((it - now + 999) / 1_000).coerceAtLeast(0) } ?: 0
    val expired = stringResource(R.string.watch_expired)
    val seconds = stringResource(R.string.watch_seconds, if (state.isLiveCode) remaining else (code.secondsRemaining ?: 0))
    val custody = stringResource(if (state.isTransferred) R.string.watch_card_on_this_watch else R.string.watch_card_on_phone)
    // Smaller than the straight row on purpose: the arc's sweep is what keeps
    // its ends below the code's corners. At 11sp the row spans ~100 degrees
    // and its ends climb to the QR's bottom corners; at this size it stays
    // within the bottom ~70 degrees, clear of the code on a 384px screen.
    val fontSize = 9.5.sp
    val glyph = 10.dp
    val gap = CurvedModifier.padding(angular = 2.dp)

    CurvedLayout(modifier = modifier, anchor = 90f, angularDirection = CurvedDirection.Angular.Reversed) {
        curvedRow(modifier = CurvedModifier.padding(radial = 2.dp), radialAlignment = CurvedAlignment.Radial.Center) {
            when {
                code.isStale -> {
                    curvedComposable(modifier = gap) { Icon(Icons.Default.Error, contentDescription = null, tint = Orange, modifier = Modifier.size(glyph)) }
                    curvedText(expired, color = Orange, fontSize = fontSize)
                }
                state.isLiveCode -> {
                    curvedComposable(modifier = gap) { Icon(Icons.Default.Refresh, contentDescription = null, tint = Tertiary, modifier = Modifier.size(glyph)) }
                    curvedText(seconds, modifier = gap, color = Tertiary, fontSize = fontSize)
                    curvedComposable(modifier = gap) { Box(Modifier.size(3.dp).clip(CircleShape).background(Tertiary)) }
                    curvedComposable(modifier = gap) {
                        Icon(if (state.isTransferred) Icons.Default.Watch else Icons.Default.Smartphone, contentDescription = null, tint = Tertiary, modifier = Modifier.size(glyph))
                    }
                    curvedText(custody, color = Tertiary, fontSize = fontSize)
                }
                code.secondsRemaining != null -> curvedText(seconds, color = Tertiary, fontSize = fontSize)
            }
        }
    }
}

/**
 * The photo spans the block's full height on the left - it is the thing a
 * human checks, so it gets the stature - and the right half stacks name,
 * number, then the card image with its status.
 */
@Composable
private fun Profile(state: WatchCardModel.UiState) {
    val snapshot = state.snapshot ?: return
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top, modifier = Modifier.fillMaxWidth().padding(top = 6.dp)) {
        val avatar = state.avatar
        Box(Modifier.size(60.dp).clip(CircleShape), contentAlignment = Alignment.Center) {
            if (avatar != null) {
                Image(avatar.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            } else {
                Icon(Icons.Default.AccountCircle, contentDescription = null, tint = Tertiary, modifier = Modifier.fillMaxSize())
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(3.dp), modifier = Modifier.weight(1f)) {
            state.holderName?.let {
                Text(it, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2)
            }
            snapshot.card.displayNumber?.let {
                Text(it, fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = Secondary)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 1.dp)) {
                val art = state.cardArt
                Box(Modifier.width(42.dp).height(27.dp).clip(RoundedCornerShape(3.dp)).background(Color(0xFF3A3A3A)), contentAlignment = Alignment.Center) {
                    if (art != null) {
                        Image(art.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                    } else {
                        Icon(Icons.Default.CreditCard, contentDescription = null, tint = Tertiary, modifier = Modifier.size(12.dp))
                    }
                }
                Column {
                    val status = snapshot.card.status
                    Text(
                        stringResource(
                            when (status) {
                                CardStatus.ACTIVE -> R.string.status_active
                                CardStatus.SUSPENDED -> R.string.status_suspended
                                CardStatus.EXPIRED -> R.string.status_expired
                                CardStatus.UNKNOWN -> R.string.status_unknown
                            },
                        ),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Medium,
                        color = when (status) {
                            CardStatus.ACTIVE -> Green
                            CardStatus.SUSPENDED -> Orange
                            CardStatus.EXPIRED -> Red
                            CardStatus.UNKNOWN -> Secondary
                        },
                        maxLines = 1,
                    )
                    snapshot.card.planName?.let {
                        Text(it, fontSize = 10.sp, fontWeight = FontWeight.Medium, color = Secondary, maxLines = 1)
                    }
                }
            }
        }
    }
}

@Composable
private fun NoCardView(state: WatchCardModel.UiState, onRetry: () -> Unit) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
    ) {
        Icon(
            if (state.isSignedOut) Icons.Default.HelpOutline else Icons.Default.Sync,
            contentDescription = null,
            tint = Secondary,
            modifier = Modifier.size(24.dp),
        )
        Text(
            stringResource(if (state.isSignedOut) R.string.watch_no_card_signed_out else R.string.watch_no_card),
            fontSize = 11.sp,
            textAlign = TextAlign.Center,
        )
        // Nothing to retry while there is no account.
        if (!state.isSignedOut) {
            Button(onClick = onRetry) { Text(stringResource(R.string.watch_try_again), fontSize = 12.sp) }
        }
    }
}

/** The same words the screen used to be replaced by, now a dialog. No retry: every one of these states already has the card. */
@Composable
private fun UnavailableDialog(state: WatchCardModel.UiState, visible: Boolean, onDismiss: () -> Unit) {
    val serious = state.unavailableIsSerious
    AlertDialog(
        visible = visible,
        onDismissRequest = onDismiss,
        icon = {
            Icon(
                if (serious) Icons.Default.Warning else Icons.Default.Smartphone,
                contentDescription = null,
                tint = if (serious) Red else Yellow,
            )
        },
        title = { Text(stringResource(unavailableTitle(state.unavailable)), textAlign = TextAlign.Center) },
        text = { Text(stringResource(unavailableDetail(state.unavailable)), fontSize = 11.sp, color = Secondary, textAlign = TextAlign.Center) },
    )
}

private fun unavailableTitle(reason: WatchCardModel.Unavailable): Int = when (reason) {
    WatchCardModel.Unavailable.SIGNED_OUT -> R.string.watch_signed_out_title
    WatchCardModel.Unavailable.REVOKED_ELSEWHERE -> R.string.watch_card_elsewhere_title
    WatchCardModel.Unavailable.REVOKED_NOT_SET_UP -> R.string.watch_revoked_not_set_up_title
    WatchCardModel.Unavailable.REVOKED -> R.string.watch_revoked_title
    WatchCardModel.Unavailable.CARD_ELSEWHERE -> R.string.watch_card_elsewhere_title
    WatchCardModel.Unavailable.PHONE_AWAY -> R.string.watch_phone_away_title
    WatchCardModel.Unavailable.PHOTO_REJECTED -> R.string.watch_photo_rejected_title
    WatchCardModel.Unavailable.PHOTO_PENDING -> R.string.watch_photo_pending_title
    WatchCardModel.Unavailable.ON_PHONE -> R.string.watch_on_phone_title
}

private fun unavailableDetail(reason: WatchCardModel.Unavailable): Int = when (reason) {
    WatchCardModel.Unavailable.SIGNED_OUT -> R.string.watch_no_card_signed_out
    WatchCardModel.Unavailable.REVOKED_ELSEWHERE -> R.string.watch_revoked_elsewhere_detail
    WatchCardModel.Unavailable.REVOKED_NOT_SET_UP -> R.string.watch_revoked_not_set_up_detail
    WatchCardModel.Unavailable.REVOKED -> R.string.watch_revoked_detail
    WatchCardModel.Unavailable.CARD_ELSEWHERE -> R.string.watch_card_elsewhere_detail
    WatchCardModel.Unavailable.PHONE_AWAY -> R.string.watch_on_phone_detail
    WatchCardModel.Unavailable.PHOTO_REJECTED -> R.string.watch_photo_rejected_detail
    WatchCardModel.Unavailable.PHOTO_PENDING -> R.string.watch_photo_pending_detail
    WatchCardModel.Unavailable.ON_PHONE -> R.string.watch_on_phone_detail
}

@Suppress("unused")
private val iconTypeCheck: ImageVector = Icons.Default.Watch
