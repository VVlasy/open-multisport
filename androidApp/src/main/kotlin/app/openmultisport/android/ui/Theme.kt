package app.openmultisport.android.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

/**
 * One green carries the brand - the app's own, the same as the icon and the
 * first card colour; everything else is stock Material. Two values, because
 * the light one disappears on a dark background.
 */
val BrandGreen = Color(0xFF1B7F5B)
val BrandGreenDark = Color(0xFF3DBA8C)

/**
 * The two warning colours the MultiSport page shares with the official app:
 * the ring and chip of a card whose photo is still being checked, and those
 * of a refused or expired one. Mirrors `MultisportPalette` in the iOS app.
 */
object MultisportPalette {
    val amber = Color(0xFFF2B300)
    val red = Color(0xFFD93025)
}

/** Semantic colours that read in both themes. */
object Tone {
    private val dark: Boolean @Composable get() = isSystemInDarkTheme()

    val green: Color @Composable get() = if (dark) Color(0xFF4CD964) else Color(0xFF2E9E4F)
    val orange: Color @Composable get() = if (dark) Color(0xFFFFA33A) else Color(0xFFE08A00)
    val red: Color @Composable get() = if (dark) Color(0xFFFF6B5F) else Color(0xFFD93025)
    val yellow: Color @Composable get() = if (dark) Color(0xFFFFD60A) else Color(0xFFC9A100)
    val purple: Color @Composable get() = if (dark) Color(0xFFBF7CE8) else Color(0xFF8E44AD)
    val secondary: Color @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant
}

@Composable
fun OpenMultisportTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val scheme = when {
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
    MaterialTheme(colorScheme = scheme, content = content)
}
