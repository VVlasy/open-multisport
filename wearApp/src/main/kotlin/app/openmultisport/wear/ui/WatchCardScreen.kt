package app.openmultisport.wear.ui

import android.os.Build
import androidx.activity.compose.BackHandler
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
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.Brush
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import androidx.compose.ui.platform.LocalDensity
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
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.render.BarcodeRenderer
import app.openmultisport.wear.R
import app.openmultisport.wear.WatchCardModel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import android.graphics.Bitmap
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.util.lerp
import kotlin.math.roundToInt

private val codeHeight = 150.dp
/** The straight status row's height, which its slot keeps on a round screen. */
private val statusLineHeight = 14.dp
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
    // The code greets every launch. The scroll position is saved with the
    // activity's state, so a recreation - the system's, or the rebuild a
    // new language from the phone triggers - would otherwise come back
    // wherever the column last was, profile page included.
    LaunchedEffect(Unit) { scrollState.scrollTo(0) }
    var showUnavailable by remember { mutableStateOf(false) }
    // The photo filling the screen: opened by a tap on the avatar, closed by
    // a tap anywhere or by itself after five seconds.
    var showPhoto by remember { mutableStateOf(false) }
    // The overlay outlives the request by its closing animation, and the
    // circle's place in the profile is where the picture grows from.
    var photoOverlayUp by remember { mutableStateOf(false) }
    var avatarBounds by remember { mutableStateOf<Rect?>(null) }
    // The developer page, behind the phone's developer mode; the system's
    // back gesture closes it rather than the app.
    var showDeveloper by remember { mutableStateOf(false) }
    if (showDeveloper) {
        BackHandler { showDeveloper = false }
        DeveloperScreen(model, state, onBack = { showDeveloper = false })
        return
    }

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
    // On a round screen the status line, while it sits at the bottom of the
    // screen, is bent along the edge, the way the system bends the time
    // along the top: a straight line down there runs into the bezel and
    // loses its last word. It belongs to the content, though, not to the
    // screen: as the column scrolls, the line straightens - its radius grows
    // until it is a line - and rides up with the profile. Square screens
    // keep the plain row.
    val round = configuration.isScreenRound
    val bendRange = with(LocalDensity.current) { 48.dp.toPx() }
    // Where the line's slot in the column sits with the column at rest, in
    // root pixels: the overlay that draws the line starts from it.
    var slotRestTop by remember { mutableFloatStateOf(-1f) }
    // 0 with the column at rest, 1 once it has scrolled by the bend range.
    val straightness = { (scrollState.value / bendRange).coerceIn(0f, 1f) }
    val layoutDirection = LocalLayoutDirection.current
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
            // Behind the content: a chevron in the gap between the code and
            // the bent line, for as long as the column is at rest.
            if (round && state.code != null && state.canShowCode && slotRestTop >= 0f && scrollState.maxValue > 0) {
                ScrollHint(scroll = { scrollState.value.toFloat() }, straightness = straightness, slotRestTop = slotRestTop, modifier = Modifier.fillMaxSize())
            }

            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(scrollState)
                    // A round screen keeps only the strip the time needs
                    // above the code, so the code can start higher and be
                    // larger; the scaffold's default leaves a wide margin.
                    .padding(
                        if (round) PaddingValues(
                            top = 27.dp,
                            bottom = padding.calculateBottomPadding(),
                            start = padding.calculateStartPadding(layoutDirection),
                            end = padding.calculateEndPadding(layoutDirection),
                        ) else padding,
                    )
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

                    // Round screens size the box to the code itself; the
                    // fixed minimum is what centred the code in a taller
                    // box and pushed it down the screen.
                    Box(Modifier.fillMaxWidth().then(if (round) Modifier else Modifier.heightIn(min = codeHeight)), contentAlignment = Alignment.Center) {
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

                    // One quiet line; withheld when the code is blurred. On a
                    // round screen only its slot lives here: the line itself
                    // is drawn by the overlay below, bent or straight as the
                    // scroll position says, from where this slot rests.
                    if (state.canShowCode) {
                        if (round) {
                            Spacer(
                                Modifier
                                    .height(statusLineHeight)
                                    .onGloballyPositioned { slotRestTop = it.positionInRoot().y + scrollState.value },
                            )
                        } else {
                            StatusLine(state, code)
                        }
                    }

                    Profile(state, onAvatarTap = { showPhoto = true }, onAvatarPlaced = { avatarBounds = it })

                    state.snapshot?.usage?.let { usage ->
                        val remaining = usage.visitsRemaining
                        Text(
                            if (remaining != null) stringResource(R.string.watch_left_this_period, remaining)
                            else stringResource(R.string.watch_visits, usage.visitsUsed),
                            fontSize = 11.sp,
                            color = Secondary,
                        )
                    }

                    if (state.isDeveloper) {
                        Button(onClick = { showDeveloper = true }, modifier = Modifier.padding(top = 4.dp)) {
                            Text("Developer", fontSize = 12.sp)
                        }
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
                Spacer(Modifier.height(12.dp))
            }

            val code = state.code
            if (round && code != null && state.canShowCode && slotRestTop >= 0f) {
                BendingStatusLine(
                    state = state,
                    code = code,
                    scroll = { scrollState.value.toFloat() },
                    slotRestTop = slotRestTop,
                    bendRange = bendRange,
                    modifier = Modifier.fillMaxSize(),
                )
            }

            // Under the time and the glyph, over the content, once there is
            // content up there to dim.
            TopFade(alpha = straightness, modifier = Modifier.fillMaxSize())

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

            // Over the lot, the refresh glyph included: the photo, as big as
            // the screen, for the person checking it.
            val avatar = state.avatar
            if (showPhoto && avatar != null) photoOverlayUp = true
            if (photoOverlayUp && avatar != null) {
                FullScreenPhoto(avatar, from = avatarBounds, visible = showPhoto, onDismiss = { showPhoto = false }, onGone = { photoOverlayUp = false })
            }
            }
        }
    }

    UnavailableDialog(state, visible = showUnavailable) { showUnavailable = false }
}

/**
 * The content dims as it slides under the time and the refresh glyph, as
 * watchOS dims it under its clock, so the glyph stays legible over a white
 * code. A straight band, and none at all while the column is at rest: it
 * comes in with the scroll, alongside the status line straightening.
 */
@Composable
private fun TopFade(alpha: () -> Float, modifier: Modifier = Modifier) {
    val background = MaterialTheme.colorScheme.background
    val depth = with(LocalDensity.current) { 30.dp.toPx() }
    Canvas(modifier) {
        val strength = alpha()
        if (strength <= 0f) return@Canvas
        drawRect(
            brush = Brush.verticalGradient(
                0f to background, 0.6f to background.copy(alpha = 0.8f), 1f to background.copy(alpha = 0f),
                startY = 0f, endY = depth,
            ),
            size = Size(size.width, depth),
            alpha = strength,
        )
    }
}

/**
 * A chevron in the gap between the code and the bent status line, saying
 * there is more below. It rests at the centre of the line's slot, and as the
 * line straightens it slides up under the code - it is drawn behind the
 * column - so it is gone by the time the profile is on its way up.
 */
@Composable
private fun ScrollHint(scroll: () -> Float, straightness: () -> Float, slotRestTop: Float, modifier: Modifier = Modifier) {
    val density = LocalDensity.current
    val lineHeightPx = with(density) { statusLineHeight.toPx() }
    val widthPx = with(density) { 12.dp.toPx() }
    val heightPx = with(density) { 6.dp.toPx() }
    val strokePx = with(density) { 2.dp.toPx() }
    val slidePx = with(density) { 34.dp.toPx() }
    var overlayTop by remember { mutableFloatStateOf(0f) }
    Canvas(modifier.onGloballyPositioned { overlayTop = it.positionInRoot().y }) {
        // At the slot's top: the bent line sits lower than the slot at rest,
        // and the chevron belongs in the gap between the code and the line.
        val restY = slotRestTop - overlayTop
        val y = restY - scroll() - slidePx * straightness()
        val cx = size.width / 2f
        val chevron = Path().apply {
            moveTo(cx - widthPx / 2f, y - heightPx / 2f)
            lineTo(cx, y + heightPx / 2f)
            lineTo(cx + widthPx / 2f, y - heightPx / 2f)
        }
        drawPath(chevron, Tertiary, style = Stroke(width = strokePx, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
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
        // whether a reader locks on at arm's length. On a round screen the
        // card's corners round off with the bezel, and the padding grows
        // with them so the rounding never bites the quiet zone - the bitmap
        // carries a one-module margin, no more.
        val round = LocalConfiguration.current.isScreenRound
        Image(
            bitmap = bitmap.asImageBitmap(),
            contentDescription = stringResource(R.string.code_description),
            filterQuality = FilterQuality.None,
            modifier = Modifier
                .fillMaxWidth(if (linear) 0.95f else if (round) 0.84f else 0.78f)
                .heightIn(max = codeHeight)
                .clip(RoundedCornerShape(if (round) 16.dp else 6.dp))
                .background(Color.White)
                .padding(if (round) 6.dp else 4.dp),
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

/** One piece of the status line, laid along the bend: a glyph, a dot or a single character. */
private sealed class LinePiece(val width: Float) {
    class Glyph(val painter: Painter, val tint: Color, val side: Float) : LinePiece(side)
    class Dot(val tint: Color, val side: Float) : LinePiece(side)
    class Letter(val layout: TextLayoutResult) : LinePiece(layout.size.width.toFloat())
    class Gap(width: Float) : LinePiece(width)
}

/**
 * [StatusLine] for a round screen, drawn by hand so its axis can bend.
 *
 * The pieces - glyphs and single letters - sit along a circle through the
 * line's apex. At rest the apex lies on the bottom edge of the screen and
 * the circle is the screen's own, which is the curved text the system uses
 * for the time; as the column scrolls by [bendRange] the circle's radius
 * grows without bound and the apex slides up to the slot the line keeps in
 * the column, so it arrives as a straight row riding with the profile.
 * Letters are placed one by one, each rotated to the tangent, which is what
 * makes any radius between the two look right. Text is measured once, at
 * the straight size, and drawn scaled down toward the edge, where a smaller
 * line keeps its ends below the code's corners.
 */
@Composable
private fun BendingStatusLine(
    state: WatchCardModel.UiState,
    code: RenderedCode,
    scroll: () -> Float,
    slotRestTop: Float,
    bendRange: Float,
    modifier: Modifier = Modifier,
) {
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

    val density = LocalDensity.current
    val measurer = rememberTextMeasurer()
    val glyphPx = with(density) { 11.dp.toPx() }
    val dotPx = with(density) { 4.dp.toPx() }
    val gapPx = with(density) { 4.dp.toPx() }
    val lineHeightPx = with(density) { statusLineHeight.toPx() }
    val edgePadPx = with(density) { 2.dp.toPx() }
    val refresh = rememberVectorPainter(Icons.Default.Refresh)
    val error = rememberVectorPainter(Icons.Default.Error)
    val device = rememberVectorPainter(if (state.isTransferred) Icons.Default.Watch else Icons.Default.Smartphone)

    fun letters(text: String, tint: Color): List<LinePiece> {
        val style = TextStyle(fontSize = 11.sp, color = tint)
        return text.map { LinePiece.Letter(measurer.measure(AnnotatedString(it.toString()), style)) }
    }
    val pieces: List<LinePiece> = remember(code.isStale, state.isLiveCode, seconds, expired, custody, state.isTransferred) {
        when {
            code.isStale -> listOf(LinePiece.Glyph(error, Orange, glyphPx), LinePiece.Gap(gapPx)) + letters(expired, Orange)
            state.isLiveCode -> listOf(LinePiece.Glyph(refresh, Tertiary, glyphPx), LinePiece.Gap(gapPx)) +
                letters(seconds, Tertiary) +
                listOf(LinePiece.Gap(gapPx), LinePiece.Dot(Tertiary, dotPx), LinePiece.Gap(gapPx), LinePiece.Glyph(device, Tertiary, glyphPx), LinePiece.Gap(gapPx)) +
                letters(custody, Tertiary)
            code.secondsRemaining != null -> letters(seconds, Tertiary)
            else -> emptyList()
        }
    }
    if (pieces.isEmpty()) return

    var overlayTop by remember { mutableFloatStateOf(0f) }
    Canvas(modifier.onGloballyPositioned { overlayTop = it.positionInRoot().y }) {
        val scrolled = scroll()
        val straightness = (scrolled / bendRange).coerceIn(0f, 1f)
        val bend = 1f - straightness
        val cx = size.width / 2f
        val cy = size.height / 2f
        // The circle the time is written on: the screen's, inset by the line.
        val edgeRadius = min(size.width, size.height) / 2f - edgePadPx - lineHeightPx / 2f
        val apexAtEdge = cy + edgeRadius
        val apexAtRest = slotRestTop - overlayTop + lineHeightPx / 2f
        // The apex slides from the edge to the slot while the bend unwinds,
        // then keeps pace with the slot as the column scrolls on.
        val apexY = (apexAtRest - scrolled) + bend * (apexAtEdge - apexAtRest)
        val curvature = bend / edgeRadius
        // Nine-and-a-half over eleven at the edge, one when straight.
        val scaleFactor = 9.5f / 11f + straightness * (1f - 9.5f / 11f)

        val total = pieces.sumOf { (it.width * scaleFactor).toDouble() }.toFloat()
        var along = -total / 2f
        for (piece in pieces) {
            val width = piece.width * scaleFactor
            val centre = along + width / 2f
            along += width
            if (piece is LinePiece.Gap) continue
            // A point `centre` along the bend, and the tangent's tilt there.
            val x: Float
            val y: Float
            val tilt: Float
            if (curvature < 1e-6f) {
                x = cx + centre; y = apexY; tilt = 0f
            } else {
                val theta = centre * curvature
                x = cx + sin(theta) / curvature
                y = apexY - (1f - cos(theta)) / curvature
                tilt = -Math.toDegrees(theta.toDouble()).toFloat()
            }
            translate(x, y) {
                rotate(tilt, pivot = Offset.Zero) {
                    scale(scaleFactor, pivot = Offset.Zero) {
                        drawPiece(piece)
                    }
                }
            }
        }
    }
}

/** Draws one piece centred on the origin. */
private fun DrawScope.drawPiece(piece: LinePiece) {
    when (piece) {
        is LinePiece.Letter -> drawText(piece.layout, topLeft = Offset(-piece.layout.size.width / 2f, -piece.layout.size.height / 2f))
        is LinePiece.Glyph -> translate(-piece.side / 2f, -piece.side / 2f) {
            with(piece.painter) { draw(Size(piece.side, piece.side), colorFilter = ColorFilter.tint(piece.tint)) }
        }
        is LinePiece.Dot -> drawCircle(piece.tint, radius = piece.side / 2f, center = Offset.Zero)
        is LinePiece.Gap -> Unit
    }
}

/**
 * The photo, the screen's own size and shape, over everything. It leaves on
 * a tap - its own, which it consumes, so the screen's tap zones stay out of
 * it - or on its own after five seconds; the timer is the composable's, so a
 * tap that removes it cancels it.
 */
@Composable
private fun FullScreenPhoto(avatar: Bitmap, from: Rect?, visible: Boolean, onDismiss: () -> Unit, onGone: () -> Unit) {
    // 0 is the circle in the profile, 1 the whole screen: the picture grows
    // out of its place and shrinks back into it, the way a window docks, and
    // the backdrop fades with it.
    val progress = remember { Animatable(0f) }
    LaunchedEffect(visible) {
        if (visible) {
            progress.animateTo(1f, spring(dampingRatio = 0.86f, stiffness = Spring.StiffnessMediumLow))
            delay(5_000)
            onDismiss()
        } else {
            progress.animateTo(0f, spring(dampingRatio = 0.9f, stiffness = Spring.StiffnessMedium))
            onGone()
        }
    }
    var origin by remember { mutableStateOf(Offset.Zero) }
    BoxWithConstraints(Modifier.fillMaxSize().onGloballyPositioned { origin = it.positionInRoot() }) {
        val w = constraints.maxWidth.toFloat()
        val h = constraints.maxHeight.toFloat()
        val p = progress.value
        val start = from?.translate(-origin.x, -origin.y) ?: Rect(w / 2f - 30f, h / 2f - 30f, w / 2f + 30f, h / 2f + 30f)
        val sx = lerp(start.width / w, 1f, p)
        val sy = lerp(start.height / h, 1f, p)
        val tx = lerp(start.center.x - w / 2f, 0f, p)
        val ty = lerp(start.center.y - h / 2f, 0f, p)
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = p))
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = onDismiss),
        )
        Image(
            avatar.asImageBitmap(),
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    scaleX = sx
                    scaleY = sy
                    translationX = tx
                    translationY = ty
                    clip = true
                    shape = RoundedCornerShape(percent = ((1f - p) * 50f).roundToInt())
                },
        )
    }
}

/**
 * The photo spans the block's full height on the left - it is the thing a
 * human checks, so it gets the stature - and the right half stacks name,
 * number, then the card image with its status. A tap on the photo shows it
 * the size of the screen; the placeholder has nothing to enlarge.
 */
@Composable
private fun Profile(state: WatchCardModel.UiState, onAvatarTap: () -> Unit, onAvatarPlaced: (Rect) -> Unit) {
    val snapshot = state.snapshot ?: return
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top, modifier = Modifier.fillMaxWidth().padding(top = 6.dp)) {
        val avatar = state.avatar
        Box(
            Modifier.size(60.dp).onGloballyPositioned { onAvatarPlaced(it.boundsInRoot()) }.clip(CircleShape).then(if (avatar != null) Modifier.clickable(onClick = onAvatarTap) else Modifier),
            contentAlignment = Alignment.Center,
        ) {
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
    WatchCardModel.Unavailable.LEASE_EXPIRED -> R.string.watch_lease_expired_title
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
    WatchCardModel.Unavailable.LEASE_EXPIRED -> R.string.watch_lease_expired_detail
    WatchCardModel.Unavailable.PHONE_AWAY -> R.string.watch_on_phone_detail
    WatchCardModel.Unavailable.PHOTO_REJECTED -> R.string.watch_photo_rejected_detail
    WatchCardModel.Unavailable.PHOTO_PENDING -> R.string.watch_photo_pending_detail
    WatchCardModel.Unavailable.ON_PHONE -> R.string.watch_on_phone_detail
}

@Suppress("unused")
private val iconTypeCheck: ImageVector = Icons.Default.Watch
