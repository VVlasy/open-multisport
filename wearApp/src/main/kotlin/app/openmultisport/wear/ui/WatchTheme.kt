package app.openmultisport.wear.ui

import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.wear.compose.material3.ColorScheme
import app.openmultisport.link.AppTheme

/**
 * The handful of colours the card screen names outright - the states, the
 * two greys, the empty artwork - in the two looks the watch can wear.
 *
 * Everything else comes through the Material colour scheme below. The
 * official app has no watch app to copy, so its MultiSport look on the wrist
 * is the phone's palette carried over: its pale ground, its ink, its teal
 * for "active". A light screen costs more on an always-on OLED than the
 * black default does, which is one more reason the default stays as it was.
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

private val multisportPalette = WatchPalette(
    green = Color(0xFF00819B),
    orange = Color(0xFFE08A00),
    red = Color(0xFFD93025),
    yellow = Color(0xFFC9A100),
    secondary = Color(0xFF6C6A78),
    tertiary = Color(0xFF8E8D99),
    artPlaceholder = Color(0xFFE3ECFD),
    scrim = Color(0xFF313133).copy(alpha = 0.75f),
)

val LocalWatchPalette = staticCompositionLocalOf { openPalette }

fun watchPalette(theme: AppTheme): WatchPalette = when (theme) {
    AppTheme.OPEN -> openPalette
    AppTheme.MULTISPORT -> multisportPalette
}

/** The Material scheme for a look: Wear's own defaults, or the official app's palette. */
fun watchColorScheme(theme: AppTheme): ColorScheme = when (theme) {
    AppTheme.OPEN -> ColorScheme()
    AppTheme.MULTISPORT -> ColorScheme(
        primary = Color(0xFF285BC4),
        primaryDim = Color(0xFF1B3F8F),
        primaryContainer = Color(0xFFE3ECFD),
        onPrimary = Color.White,
        onPrimaryContainer = Color(0xFF1B3F8F),
        secondary = Color(0xFF00819B),
        secondaryDim = Color(0xFF00596B),
        secondaryContainer = Color(0xFFD6EBF0),
        onSecondary = Color.White,
        onSecondaryContainer = Color(0xFF00596B),
        tertiary = Color(0xFF00819B),
        tertiaryDim = Color(0xFF00596B),
        tertiaryContainer = Color(0xFFD6EBF0),
        onTertiary = Color.White,
        onTertiaryContainer = Color(0xFF00596B),
        surfaceContainerLow = Color(0xFFFFFFFF),
        surfaceContainer = Color(0xFFFFFFFF),
        surfaceContainerHigh = Color(0xFFF1F3F7),
        onSurface = Color(0xFF2F2F31),
        onSurfaceVariant = Color(0xFF6C6A78),
        outline = Color(0xFFA5A4AC),
        outlineVariant = Color(0xFFE6E9F0),
        background = Color(0xFFF8F9FB),
        onBackground = Color(0xFF2F2F31),
        error = Color(0xFFD93025),
        errorDim = Color(0xFFB3261E),
        errorContainer = Color(0xFFFFDAD6),
        onError = Color.White,
        onErrorContainer = Color(0xFF410002),
    )
}
