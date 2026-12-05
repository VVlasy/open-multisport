package app.openmultisport.android.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import app.openmultisport.link.AppTheme

/**
 * One green carries the brand - the app's own, the same as the icon and the
 * first card colour; everything else is stock Material. Two values, because
 * the light one disappears on a dark background.
 */
val BrandGreen = Color(0xFF1B7F5B)
val BrandGreenDark = Color(0xFF3DBA8C)

/** The look in force, for the few places that draw differently rather than merely in other colours. */
val LocalAppTheme = staticCompositionLocalOf { AppTheme.default }

/**
 * The official app's palette, as sampled from its store listing and its icon.
 *
 * Light only: the official app has no dark mode, and a 1:1 look that
 * invented one would not be 1:1. Hex values are what the screenshots give;
 * the decompiled resource dictionary, once in hand, replaces them here and
 * nowhere else.
 */
object MultisportPalette {
    /** The brand blue of the icon and of every link and outline glyph. */
    val blue = Color(0xFF285BC4)
    val blueSoft = Color(0xFFE3ECFD)
    /** The pale ground every page sits on. */
    val ground = Color(0xFFF8F9FB)
    /** Cards, the top bar, the tab bar. */
    val card = Color(0xFFFFFFFF)
    /** The one filled button: the "Generate QR code" pill. */
    val ink = Color(0xFF313133)
    /** "Active" and "Verified": a teal, not the brand blue. */
    val teal = Color(0xFF00819B)
    val tealSoft = Color(0xFFD6EBF0)
    /** The ring around a card whose identity is still being checked. */
    val amber = Color(0xFFF2B300)
    val text = Color(0xFF2F2F31)
    val textSecondary = Color(0xFF6C6A78)
    val textTertiary = Color(0xFFA5A4AC)
    val hairline = Color(0xFFE6E9F0)
    val red = Color(0xFFD93025)
}

/** Semantic colours that read in both themes. */
object Tone {
    private val dark: Boolean @Composable get() = isSystemInDarkTheme() && LocalAppTheme.current != AppTheme.MULTISPORT
    private val multisport: Boolean @Composable get() = LocalAppTheme.current == AppTheme.MULTISPORT

    val green: Color @Composable get() = when {
        multisport -> MultisportPalette.teal
        dark -> Color(0xFF4CD964)
        else -> Color(0xFF2E9E4F)
    }
    val orange: Color @Composable get() = if (dark) Color(0xFFFFA33A) else Color(0xFFE08A00)
    val red: Color @Composable get() = if (dark) Color(0xFFFF6B5F) else Color(0xFFD93025)
    val yellow: Color @Composable get() = if (dark) Color(0xFFFFD60A) else Color(0xFFC9A100)
    val purple: Color @Composable get() = if (dark) Color(0xFFBF7CE8) else Color(0xFF8E44AD)
    val secondary: Color @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant
}

private val multisportScheme: ColorScheme = lightColorScheme(
    primary = MultisportPalette.blue,
    onPrimary = Color.White,
    primaryContainer = MultisportPalette.blueSoft,
    onPrimaryContainer = Color(0xFF1B3F8F),
    secondary = MultisportPalette.blue,
    onSecondary = Color.White,
    // The tab bar's selection pill.
    secondaryContainer = MultisportPalette.blueSoft,
    onSecondaryContainer = MultisportPalette.blue,
    tertiary = MultisportPalette.teal,
    onTertiary = Color.White,
    tertiaryContainer = MultisportPalette.tealSoft,
    onTertiaryContainer = Color(0xFF00596B),
    background = MultisportPalette.ground,
    onBackground = MultisportPalette.text,
    // White chrome - the top bar, the tab bar, every card - on the pale ground.
    surface = MultisportPalette.card,
    onSurface = MultisportPalette.text,
    surfaceVariant = Color(0xFFEEF1F6),
    onSurfaceVariant = MultisportPalette.textSecondary,
    surfaceContainerLowest = MultisportPalette.card,
    surfaceContainerLow = MultisportPalette.card,
    surfaceContainer = MultisportPalette.card,
    surfaceContainerHigh = Color(0xFFF1F3F7),
    surfaceContainerHighest = Color(0xFFE9ECF2),
    outline = MultisportPalette.textTertiary,
    outlineVariant = MultisportPalette.hairline,
    error = MultisportPalette.red,
    onError = Color.White,
)

/**
 * @param theme which look to draw. The MultiSport look ignores the system's
 * dark setting on purpose - see [MultisportPalette].
 */
@Composable
fun OpenMultisportTheme(theme: AppTheme = AppTheme.default, content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val scheme = when {
        theme == AppTheme.MULTISPORT -> multisportScheme
        dark -> darkColorScheme(
            primary = BrandGreenDark,
            onPrimary = Color.White,
            primaryContainer = Color(0xFF0E3F2E),
            onPrimaryContainer = Color(0xFFC9F0DF),
            secondary = BrandGreenDark,
            // The tab bar's selection pill draws in secondaryContainer; left
            // at Material's default it would be lavender beside a green FAB.
            secondaryContainer = Color(0xFF0E3F2E),
            onSecondaryContainer = Color(0xFFC9F0DF),
        )
        else -> lightColorScheme(
            primary = BrandGreen,
            onPrimary = Color.White,
            primaryContainer = Color(0xFFD3F0E3),
            onPrimaryContainer = Color(0xFF053021),
            secondary = BrandGreen,
            secondaryContainer = Color(0xFFD3F0E3),
            onSecondaryContainer = Color(0xFF053021),
        )
    }
    CompositionLocalProvider(LocalAppTheme provides theme) {
        MaterialTheme(colorScheme = scheme, content = content)
    }
}
