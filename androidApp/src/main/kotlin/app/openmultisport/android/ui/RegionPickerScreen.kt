package app.openmultisport.android.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.openmultisport.android.CoreEnvironment
import app.openmultisport.android.R

/**
 * Picks the membership provider's region (country). The first step of adding
 * a membership card, and reachable again from Settings. The choice sets the API's country/language
 * path segments and the sign-in `country_code`, so it must match the account.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RegionPickerScreen(
    current: String?,
    onSelect: (String) -> Unit,
    onCancel: (() -> Unit)? = null,
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.region_select_title)) },
                navigationIcon = {
                    if (onCancel != null) {
                        TextButton(onClick = onCancel) { Text(stringResource(R.string.common_cancel)) }
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            SettingsSection(
                title = stringResource(R.string.region),
                footer = stringResource(R.string.region_footer),
            ) {
                CoreEnvironment.regions.forEachIndexed { index, region ->
                    if (index > 0) RowDivider()
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onSelect(region.code) }
                            .padding(vertical = 12.dp),
                    ) {
                        Text(flagEmoji(region.code), style = MaterialTheme.typography.titleLarge)
                        Text(region.displayName, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
                        if (current == region.code) {
                            Icon(Icons.Default.Check, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                        }
                    }
                }
            }
        }
    }
}

/** The flag emoji for a 2-letter ISO country code (regional indicators). */
fun flagEmoji(code: String): String {
    val base = 0x1F1E6 - 'A'.code
    val builder = StringBuilder()
    for (character in code.uppercase()) {
        if (character in 'A'..'Z') builder.appendCodePoint(base + character.code)
    }
    return if (builder.isEmpty()) "🏳️" else builder.toString()
}
