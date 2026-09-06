package app.openmultisport.android.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

/**
 * One subtle MultiSport blue carries the brand; everything else is stock
 * Material. Two values, because the light one disappears on a dark background.
 */
val MultisportBlue = Color(0xFF0073BA)
val MultisportBlueDark = Color(0xFF3C98DA)

/** Semantic colours that read in both themes. */
object Tone {
    val green: Color @Composable get() = if (isSystemInDarkTheme()) Color(0xFF4CD964) else Color(0xFF2E9E4F)
    val orange: Color @Composable get() = if (isSystemInDarkTheme()) Color(0xFFFFA33A) else Color(0xFFE08A00)
    val red: Color @Composable get() = if (isSystemInDarkTheme()) Color(0xFFFF6B5F) else Color(0xFFD93025)
    val yellow: Color @Composable get() = if (isSystemInDarkTheme()) Color(0xFFFFD60A) else Color(0xFFC9A100)
    val purple: Color @Composable get() = if (isSystemInDarkTheme()) Color(0xFFBF7CE8) else Color(0xFF8E44AD)
    val secondary: Color @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant
}

@Composable
fun OpenMultisportTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val scheme = if (dark) {
        darkColorScheme(
            primary = MultisportBlueDark,
            onPrimary = Color.White,
            primaryContainer = Color(0xFF0D3B5C),
            onPrimaryContainer = Color(0xFFCCE6F8),
            secondary = MultisportBlueDark,
        )
    } else {
        lightColorScheme(
            primary = MultisportBlue,
            onPrimary = Color.White,
            primaryContainer = Color(0xFFD6ECFA),
            onPrimaryContainer = Color(0xFF00284A),
            secondary = MultisportBlue,
        )
    }
    MaterialTheme(colorScheme = scheme, content = content)
}
