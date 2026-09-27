package app.openmultisport.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ChevronRight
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
import androidx.compose.material3.Surface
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.openmultisport.android.PairedWatch
import app.openmultisport.android.R

enum class Handoff { TO_WATCH, TO_PHONE }

/**
 * Waits for the watch to acknowledge a hand-off, in either direction.
 *
 * Both rides are Data Layer items: guaranteed, but not immediate - they land
 * when the watch next connects. Without this the buttons would look like they
 * had done something instant, and there would be no way to tell whether the
 * watch had actually taken the card or let go of it. The confirmation lives
 * *inside* the sheet: which watch, what will happen, go, watching it happen,
 * done.
 *
 * @param watches the watches with the app. With more than one, the sheet asks
 * which gets the card before anything else: every paired watch receives the
 * hand-off, and only the one it names takes it.
 * @param onConfirm called with the chosen watch's id, or null when there was
 * nothing to choose.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CustodyProgressSheet(
    handoff: Handoff,
    blocked: TransferBlock?,
    isPending: Boolean,
    watches: List<PairedWatch> = emptyList(),
    onConfirm: (watchId: String?) -> Unit,
    onDismiss: () -> Unit,
) {
    var confirmed by remember { mutableStateOf(false) }
    var chosen by remember { mutableStateOf<PairedWatch?>(null) }
    val needsWatchChoice = handoff == Handoff.TO_WATCH && watches.size > 1
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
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
                !confirmed && needsWatchChoice && chosen == null -> {
                    WatchChoice(watches, onChoose = { chosen = it }, onCancel = onDismiss)
                }
                !confirmed -> {
                    Icon(
                        if (handoff == Handoff.TO_WATCH) Icons.Default.Watch else Icons.Default.Smartphone,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(40.dp),
                    )
                    Text(
                        when {
                            handoff == Handoff.TO_PHONE -> stringResource(R.string.custody_confirm_title_phone)
                            chosen != null -> stringResource(R.string.custody_confirm_title_watch_named, chosen!!.name)
                            else -> stringResource(R.string.custody_confirm_title_watch)
                        },
                        style = MaterialTheme.typography.titleMedium,
                        textAlign = TextAlign.Center,
                    )
                    Text(
                        stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_confirm_detail_watch else R.string.custody_confirm_detail_phone),
                        style = MaterialTheme.typography.bodyMedium,
                        color = Tone.secondary,
                        textAlign = TextAlign.Center,
                    )
                    Button(onClick = { confirmed = true; onConfirm(chosen?.deviceId) }) {
                        Text(stringResource(if (handoff == Handoff.TO_WATCH) R.string.custody_action_watch else R.string.custody_action_phone))
                    }
                    if (chosen != null) {
                        TextButton(onClick = { chosen = null }) { Text(stringResource(R.string.custody_choose_another)) }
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
                Button(onClick = onDismiss) {
                    Text(stringResource(if (isPending) R.string.common_close else R.string.common_done))
                }
            }
        }
    }
}

/**
 * The step before the confirmation, when more than one watch has the app.
 *
 * A watch whose app has never run has not said who it is, so a hand-off
 * cannot be addressed to it yet. It is listed anyway, with what to do, rather
 * than left out: a missing watch reads as a bug.
 */
@Composable
private fun WatchChoice(watches: List<PairedWatch>, onChoose: (PairedWatch) -> Unit, onCancel: () -> Unit) {
    Icon(Icons.Default.Watch, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(40.dp))
    Text(stringResource(R.string.custody_choose_title), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
    Text(stringResource(R.string.custody_choose_detail), style = MaterialTheme.typography.bodyMedium, color = Tone.secondary, textAlign = TextAlign.Center)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
        for (watch in watches) {
            val choosable = watch.deviceId != null
            Surface(
                onClick = { onChoose(watch) },
                enabled = choosable,
                shape = MaterialTheme.shapes.medium,
                tonalElevation = 2.dp,
                modifier = Modifier.fillMaxWidth().alpha(if (choosable) 1f else 0.6f),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.padding(12.dp),
                ) {
                    Icon(Icons.Default.Watch, contentDescription = null)
                    Column(modifier = Modifier.weight(1f)) {
                        Text(watch.name, style = MaterialTheme.typography.bodyLarge)
                        Text(
                            stringResource(
                                when {
                                    !choosable -> R.string.custody_choose_unidentified
                                    watch.isNearby -> R.string.custody_choose_connected
                                    else -> R.string.custody_choose_away
                                },
                            ),
                            style = MaterialTheme.typography.bodySmall,
                            color = Tone.secondary,
                        )
                    }
                    if (choosable) Icon(Icons.Default.ChevronRight, contentDescription = null, tint = Tone.secondary)
                }
            }
        }
    }
    TextButton(onClick = onCancel) { Text(stringResource(R.string.common_cancel)) }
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
