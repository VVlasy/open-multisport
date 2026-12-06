package app.openmultisport.wear.ui

import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

/**
 * The handful of colours the card screen names outright - the states, the
 * two greys, the empty artwork. Everything else is Wear's own Material
 * scheme.
 */
class WatchPalette(
    val green: Color,
    val orange: Color,
    val red: Color,
    val yellow: Color,
    val secondary: Color,
    val tertiary: Color,
    /** Behind the card artwork when the phone has sent none. */
    val artPlaceholder: Color,
    /** Behind a blurred code's glyph. */
    val scrim: Color,
)

private val openPalette = WatchPalette(
    green = Color(0xFF4CD964),
    orange = Color(0xFFFFA33A),
    red = Color(0xFFFF6B5F),
    yellow = Color(0xFFFFD60A),
    secondary = Color(0xFFB0B0B0),
    tertiary = Color(0xFF7A7A7A),
    artPlaceholder = Color(0xFF3A3A3A),
    scrim = Color.Black.copy(alpha = 0.55f),
)

val LocalWatchPalette = staticCompositionLocalOf { openPalette }
