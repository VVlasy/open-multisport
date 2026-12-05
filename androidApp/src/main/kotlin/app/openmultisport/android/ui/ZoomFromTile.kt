package app.openmultisport.android.ui

import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp

/**
 * A screen growing out of a tile, the way a window grows out of its icon in
 * the Mac's Dock - the twin of the iPhone app's `ZoomFromTile`.
 *
 * [open] 0 is the screen shrunk into [source] - scaled to the tile's width,
 * cut to the tile's height with the tile's rounded corners, sat where the
 * tile is - and 1 is the screen as it is. Both rects are in window
 * coordinates; [area] is where the screen itself sits. The scale is uniform,
 * so the text never stretches; what changes shape is the cut-out.
 */
fun Modifier.zoomFromTile(source: Rect, area: Rect, open: Float): Modifier = graphicsLayer {
    if (open >= 1f || area.width <= 0f) return@graphicsLayer
    val from = if (source == Rect.Zero) {
        Rect(area.center.x - area.width * 0.3f, area.center.y - area.width * 0.2f, area.center.x + area.width * 0.3f, area.center.y + area.width * 0.2f)
    } else source
    val p = 1f - open
    val scale = from.width / area.width
    val s = 1f + (scale - 1f) * p
    transformOrigin = TransformOrigin(0.5f, 0f)
    scaleX = s
    scaleY = s
    translationX = (from.center.x - area.center.x) * p
    translationY = (from.top - area.top) * p
    alpha = 1f - 0.6f * p * p
    val cutHeight = area.height + (from.height / scale - area.height) * p
    val corner = 14.dp.toPx() / scale * p
    shape = TileCut(cutHeight, corner)
    clip = true
}

private class TileCut(private val height: Float, private val corner: Float) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline =
        Outline.Rounded(RoundRect(0f, 0f, size.width, height.coerceIn(1f, size.height), CornerRadius(corner)))
}
