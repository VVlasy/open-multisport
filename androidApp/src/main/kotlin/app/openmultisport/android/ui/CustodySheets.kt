package app.openmultisport.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material.icons.filled.Watch
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.R
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Row
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.VerticalDivider

enum class Handoff { TO_WATCH, TO_PHONE }

/**
 * Waits for the watch to acknowledge a hand-off, in either direction.
 *
 * Both rides are Data Layer items: guaranteed, but not immediate - they land
 * when the watch next connects. Without this the buttons would look like they
 * had done something instant, and there would be no way to tell whether the
 * watch had actually taken the card or let go of it. The confirmation lives
 * *inside* the sheet: what will happen, go, watching it happen, done.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CustodyProgressSheet(
    handoff: Handoff,
    blocked: TransferBlock?,
    isPending: Boolean,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) = CustodyProgressSheet(handoff, blocked, isPending, emptyList(), { onConfirm() }, onDismiss = onDismiss)

/**
 * @param targets the watches a hand-off can go to. With more than one kind in
 * reach - a Wear OS watch and a Garmin, say - the sheet asks which first;
 * with exactly one it goes straight to the confirmation.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CustodyProgressSheet(
    handoff: Handoff,
    blocked: TransferBlock?,
    isPending: Boolean,
    targets: List<CardViewModel.TransferTarget>,
    onConfirm: (CardViewModel.TransferTarget?) -> Unit,
    onCancel: ((CardViewModel.TransferTarget?) -> Unit)? = null,
    onDismiss: () -> Unit,
) {
    var confirmed by remember { mutableStateOf(false) }
    var chosen by remember { mutableStateOf(targets.singleOrNull()) }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    // Closed with the hand-off still unconfirmed: it is withdrawn. A sheet
    // that goes away leaving a hand-off queued hands the card to a watch
    // nobody is looking at.
    val dismiss = {
        if (handoff == Handoff.TO_WATCH && confirmed && isPending) onCancel?.invoke(chosen)
        onDismiss()
    }

    ModalBottomSheet(onDismissRequest = dismiss, sheetState = sheetState) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 8.dp).padding(bottom = 24.dp),
        ) {
            when {
                blocked != null -> {
                    Icon(blocked.icon, contentDescription = null, tint = blocked.tint, modifier = Modifier.size(40.dp))
                    Text(blocked.title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                    Text(blocked.detail, style = MaterialTheme.typography.bodyMedium, color = Tone.secondary, textAlign = TextAlign.Center)
                    Button(onClick = onDismiss) { Text(stringResource(R.string.common_ok)) }
                }
                handoff == Handoff.TO_WATCH && chosen == null && targets.size > 1 -> {
                    Icon(Icons.Default.Watch, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(40.dp))
                    Text(stringResource(R.string.custody_choose_watch_title), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                    Text(stringResource(R.string.custody_choose_watch_detail), style = MaterialTheme.typography.bodyMedium, color = Tone.secondary, textAlign = TextAlign.Center)
                    // The same two glyphs as the Card screen's first card, side
                    // by side and split by a line: the glyphs are the buttons.
                    HorizontalDivider()
                    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min)) {
                        targets.forEachIndexed { index, target ->
                            if (index > 0) VerticalDivider(Modifier.fillMaxHeight())
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier.weight(1f).clickable { chosen = target }.padding(vertical = 10.dp),
                            ) {
                                Icon(
                                    if (target is CardViewModel.TransferTarget.Garmin) Icons.Default.Sensors else Icons.Default.Watch,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.size(42.dp),
                                )
                                Text(
                                    when (target) {
                                        CardViewModel.TransferTarget.Wear -> stringResource(R.string.custody_target_wear)
                                        is CardViewModel.TransferTarget.Garmin -> target.device.name
                                    },
                                    style = MaterialTheme.typography.titleSmall,
                                    color = MaterialTheme.colorScheme.primary,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }
                    TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_cancel)) }
                }
                !confirmed -> {
                    Icon(
                        if (handoff == Handoff.TO_WATCH) Icons.Default.Watch else Icons.Default.Smartphone,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(40.dp),
                    )
                    Text(
                        stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_confirm_title_watch else R.string.custody_confirm_title_phone),
                        style = MaterialTheme.typography.titleMedium,
                        textAlign = TextAlign.Center,
                    )
                    Text(
                        stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_confirm_detail_watch else R.string.custody_confirm_detail_phone),
                        style = MaterialTheme.typography.bodyMedium,
                        color = Tone.secondary,
                        textAlign = TextAlign.Center,
                    )
                    val garmin = chosen as? CardViewModel.TransferTarget.Garmin
                    if (garmin != null) {
                        Text(
                            stringResource(R.string.custody_confirm_garmin_note, garmin.device.name),
                            style = MaterialTheme.typography.bodySmall,
                            color = Tone.secondary,
                            textAlign = TextAlign.Center,
                        )
                    }
                    Button(onClick = { confirmed = true; onConfirm(chosen) }) {
                        Text(stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_action_watch else R.string.custody_action_phone))
                    }
                    TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_cancel)) }
                }
                isPending -> {
                    CircularProgressIndicator(modifier = Modifier.size(40.dp))
                    Text(
                        stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_pending_title_watch else R.string.custody_pending_title_phone),
                        style = MaterialTheme.typography.titleMedium,
                        textAlign = TextAlign.Center,
                    )
                    Text(
                        stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_pending_detail_watch else R.string.custody_pending_detail_phone),
                        style = MaterialTheme.typography.bodyMedium,
                        color = Tone.secondary,
                        textAlign = TextAlign.Center,
                    )
                }
                else -> {
                    Icon(Icons.Default.CheckCircle, contentDescription = null, tint = Tone.green, modifier = Modifier.size(48.dp))
                    Text(
                        stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_done_title_watch else R.string.custody_done_title_phone),
                        style = MaterialTheme.typography.titleMedium,
                        textAlign = TextAlign.Center,
                    )
                    Text(
                        stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_done_detail_watch else R.string.custody_done_detail_phone),
                        style = MaterialTheme.typography.bodyMedium,
                        color = Tone.secondary,
                        textAlign = TextAlign.Center,
                    )
                }
            }
            // Only once underway: the confirm page has its own pair of buttons.
            if (confirmed && blocked == null) {
                Button(onClick = dismiss) {
                    Text(stringResource(if (isPending) R.string.common_close else R.string.common_done))
                }
            }
        }
    }
}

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
