package app.openmultisport.android.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.roundToInt
import kotlin.math.sin

// Opening a card is the Wallet app's - the twin of the iPhone app's
// CardFlight: the card itself leaves its place in the stack and flies up to
// where its page shows it - the same face, full width at the top of the page -
// while the page comes up around it and the other cards slide down out of the
// way. Closing flies it back down into its slot.
//
// The page marks where its card sits with cardAnchor(); the root measures
// that, flies a copy of the tile between the slot and the anchor, and hides
// the real one at each end while the copy is in the air.

/** False while the card is in the air: the page's own copy stays hidden until the flying one lands. */
val LocalCardLanded = compositionLocalOf { true }

/** Where a page's card sits, in window coordinates, for the flight to aim at. */
val LocalReportCardAnchor = compositionLocalOf<(Rect) -> Unit> { {} }

/** Marks this as the page's card, the place the wallet's card flies to. */
fun Modifier.cardAnchor(): Modifier = composed {
    val landed = LocalCardLanded.current
    val report = LocalReportCardAnchor.current
    this
        .onGloballyPositioned { report(it.boundsInWindow()) }
        .graphicsLayer { alpha = if (landed) 1f else 0f }
}

/** The card at the top of its page, as wide as the page and card-shaped: the wallet's tile, where it lands. */
@Composable
fun PageCard(tile: WalletTile, modifier: Modifier = Modifier) {
    WalletCardFace(
        tile,
        modifier = modifier
            .fillMaxWidth()
            .aspectRatio(CARD_ASPECT)
            .cardAnchor(),
    )
}

/**
 * The copy of the card in the air: at [progress] 0 the tile in the stack, at 1
 * the card on the page. [from] and [to] are in window coordinates, [area] is
 * where the box this is placed in sits.
 */
@Composable
fun FlyingCard(tile: WalletTile, from: Rect, to: Rect, area: Rect, progress: () -> Float, fadesText: Boolean) {
    val density = LocalDensity.current
    val p = progress()
    val target = if (to == Rect.Zero) from else to
    val left = from.left + (target.left - from.left) * p - area.left
    val top = from.top + (target.top - from.top) * p - area.top
    val width = from.width + (target.width - from.width) * p
    val height = from.height + (target.height - from.height) * p
    val lift = sin(PI * p.coerceIn(0f, 1f)).toFloat()
    Box(Modifier.fillMaxSize()) {
        WalletCardFace(
            tile,
            modifier = Modifier
                .offset { IntOffset(left.roundToInt(), top.roundToInt()) }
                .size(with(density) { width.coerceAtLeast(1f).toDp() }, with(density) { height.coerceAtLeast(1f).toDp() }),
            // Lifted while it travels, settled at both ends.
            elevation = (6 + 10 * lift).dp,
            textAlpha = { if (fadesText) 1f - p.coerceIn(0f, 1f) else 1f },
        )
    }
}

/**
 * The page around the card: it comes up as the card flies in and goes as the
 * card flies back, mostly in the second half of the way in and the first half
 * of the way out, so the card is seen leaving and arriving.
 */
fun pageAlpha(progress: Float): Float {
    val t = ((progress - 0.25f) / 0.7f).coerceIn(0f, 1f)
    return t * t * (3f - 2f * t)
}
