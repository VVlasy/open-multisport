package app.openmultisport.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.openmultisport.android.R

/**
 * Invites setting the virtual card up on this device.
 *
 * Not an error and not styled as one: everyone signing in on a new phone
 * lands here - their card is simply active somewhere else. It cannot be
 * swiped away: the app has nothing to offer in this state, so dismissing
 * would leave a screen that looks usable and is not. One deliberate exit.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CardElsewhereSheet(onSetUp: () -> Unit, onSignOut: () -> Unit) {
    val sheetState = rememberModalBottomSheetState(
        skipPartiallyExpanded = true,
        confirmValueChange = { it != SheetValue.Hidden },
    )
    BackHandler { }
    ModalBottomSheet(
        onDismissRequest = {},
        sheetState = sheetState,
        properties = ModalBottomSheetProperties(shouldDismissOnBackPress = false),
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier.fillMaxWidth().padding(24.dp),
        ) {
            Icon(Icons.Default.CreditCard, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(44.dp))
            Text(stringResource(R.string.elsewhere_title), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            Text(stringResource(R.string.elsewhere_detail), style = MaterialTheme.typography.bodyMedium, color = Tone.secondary, textAlign = TextAlign.Center)
            Button(onClick = onSetUp, modifier = Modifier.fillMaxWidth()) { Text(stringResource(R.string.setup_on_this_phone)) }
            // No "check again": a refresh cannot make this device the
            // registered one. Only setting the card up here moves it.
            TextButton(onClick = onSignOut) { Text(stringResource(R.string.sign_out), color = Tone.red) }
        }
    }
}
