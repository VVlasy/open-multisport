package app.openmultisport.android.ui

import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt

// Opening a card is the Wallet app's - the twin of the iPhone app's
// CardFlight: the card itself leaves its place in the stack and flies to
// where its page shows the card - the art thumbnail beside the card's facts,
// the coloured header of a card of your own, the MultiSport look's artwork -
// changing shape and corners on the way and handing over to it as it lands,
// while the page comes up around it and the other cards slide down out of the
// way. Closing flies it back down into its slot.
//
// The page marks where its card sits with cardAnchor(); the root measures
// that, flies a copy of the tile between the slot and the anchor, and hides
// the real one at each end while the copy is in the air.

/** False while the card is in the air: the page's own copy stays hidden until the flying one lands. */
val LocalCardLanded = compositionLocalOf { true }

/** The spot on a page the card flies to: where it sits, in window coordinates, and its corners. */
data class CardAnchorFrame(val rect: Rect, val corner: Dp) {
    companion object {
        val None = CardAnchorFrame(Rect.Zero, CARD_CORNER)
    }
}

/** Where a page's card sits, for the flight to aim at. */
val LocalReportCardAnchor = compositionLocalOf<(CardAnchorFrame) -> Unit> { {} }

/** Marks this as the page's card, the place the wallet's card flies to. */
fun Modifier.cardAnchor(corner: Dp): Modifier = composed {
    val landed = LocalCardLanded.current
    val report = LocalReportCardAnchor.current
    this
        .onGloballyPositioned { report(CardAnchorFrame(it.boundsInWindow(), corner)) }
        .graphicsLayer { alpha = if (landed) 1f else 0f }
}

/**
 * The copy of the card in the air: at [progress] 0 the tile in the stack, at 1
 * the card on the page. [from] and [to] are in window coordinates, [area] is
 * where the box this is placed in sits. The tile's words go on the way: the
 * page draws the card its own way, so what arrives is the card's shape and
 * colour, and the page's copy takes over.
 */
@Composable
fun FlyingCard(
    tile: WalletTile,
    from: Rect,
    to: CardAnchorFrame,
    area: Rect,
    /**
     * Where the top of the next card down the stack is at progress 0, in
     * window pixels. That card lies over this one in the stack, and slides
     * [awayDistance] down as the flight goes out and back up as it returns,
     * on the same progress. The flying card is cut off at its top, so it is
     * always under it, never across it, and whole once it is out of the way.
     * Null for the last card, which nothing lies over.
     */
    nextCardTopAtHome: Float? = null,
    awayDistance: Float = 0f,
    progress: () -> Float,
) {
    val density = LocalDensity.current
    // Held between the two ends: a spring runs a touch past them, and a card
    // that shrank past its place and then snapped to the page's own copy was
    // a visible jump in size as it landed.
    val p = progress().coerceIn(0f, 1f)
    val target = if (to.rect == Rect.Zero) from else to.rect
    val left = from.left + (target.left - from.left) * p - area.left
    val top = from.top + (target.top - from.top) * p - area.top
    val width = from.width + (target.width - from.width) * p
    val height = from.height + (target.height - from.height) * p
    // The next card down, where it is now, in this card's own coordinates.
    val cornerPx = with(density) { CARD_CORNER.toPx() }
    val next = nextCardTopAtHome?.let {
        Rect(
            offset = Offset(from.left - area.left - left, it - area.top + awayDistance * p - top),
            size = from.size,
        )
    }
    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier
                .offset { IntOffset(left.roundToInt(), top.roundToInt()) }
                .size(with(density) { width.coerceAtLeast(1f).toDp() }, with(density) { height.coerceAtLeast(1f).toDp() })
                // Under the next card, not cut off at a line: that card's
                // shape, rounded corners and all, is taken out of this one,
                // so its corners show this card behind them as they do in the
                // stack. A straight cut left them on the page behind - black
                // on a black card, which looked like a card with no corners.
                .drawWithContent {
                    if (next == null) {
                        drawContent()
                    } else {
                        val hole = Path().apply { addRoundRect(RoundRect(next, CornerRadius(cornerPx))) }
                        clipPath(hole, ClipOp.Difference) { this@drawWithContent.drawContent() }
                    }
                },
        ) {
            WalletCardFace(
                tile,
                modifier = Modifier.fillMaxSize(),
                // One shadow the whole way, not one that changes every frame.
                elevation = 10.dp,
                textAlpha = { (1f - p * 1.6f).coerceAtLeast(0f) },
                corner = CARD_CORNER + (to.corner - CARD_CORNER) * p,
            )
        }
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
