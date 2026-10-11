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
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.rememberCoroutineScope
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.WatchChoice
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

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
    onCancelReturn: (() -> Unit)? = null,
    onForceRemove: (() -> Unit)? = null,
    holderAppGone: Boolean = false,
    onRestoreFromServer: (suspend () -> Boolean)? = null,
    onDismiss: () -> Unit,
) = CustodyProgressSheet(handoff, blocked, isPending, null, { onConfirm() }, onCancelReturn = onCancelReturn, onForceRemove = onForceRemove, holderAppGone = holderAppGone, onRestoreFromServer = onRestoreFromServer, onDismiss = onDismiss)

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
    /** For a hand-off to a watch: the links the glyphs answer from. */
    viewModel: CardViewModel? = null,
    onConfirm: (CardViewModel.TransferTarget?) -> Unit,
    onCancel: ((CardViewModel.TransferTarget?) -> Unit)? = null,
    /** For a return: called off before the watch answered. */
    onCancelReturn: (() -> Unit)? = null,
    /** For a return the watch is not answering: the card taken back by force. */
    onForceRemove: (() -> Unit)? = null,
    /** For a return: the watch holding the card has lost the app, by a definite answer. */
    holderAppGone: Boolean = false,
    /** For a watch the app is gone from: the card taken back from the server instead. Answers whether it worked. */
    onRestoreFromServer: (suspend () -> Boolean)? = null,
    onDismiss: () -> Unit,
) {
    var confirmed by remember { mutableStateOf(false) }
    var restoring by remember { mutableStateOf(false) }
    var restoreFailed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    // Half a minute of a return without the watch letting go, and the way out
    // for a watch that is lost or cannot be reached is offered.
    var waitedTooLong by remember { mutableStateOf(false) }
    LaunchedEffect(confirmed, isPending, handoff) {
        waitedTooLong = false
        if (handoff == Handoff.TO_PHONE && confirmed && isPending) {
            delay(30_000)
            waitedTooLong = true
        }
    }
    // The watch taken, once a glyph has been tapped and it can take the card.
    var chosen by remember { mutableStateOf<CardViewModel.TransferTarget?>(null) }
    // Why the kind just tapped cannot take the card, shown in place of the glyphs.
    var kindBlock by remember { mutableStateOf<TransferBlock?>(null) }
    // Garmin was tapped with no watch of its own to offer: Garmin Connect is
    // being asked, and the sheet carries on by itself when it answers.
    var awaitingGarmin by remember { mutableStateOf(false) }
    var pickingGarmin by remember { mutableStateOf(false) }
    val garminDevices by (viewModel?.garmin?.devices ?: kotlinx.coroutines.flow.MutableStateFlow(emptyList())).collectAsStateWithLifecycle()
    val watchChoiceNow by WatchChoice.current.collectAsStateWithLifecycle()
    val garminProbing by (viewModel?.garmin?.probing ?: kotlinx.coroutines.flow.MutableStateFlow(0)).collectAsStateWithLifecycle()
    val wearBlockNow = viewModel?.let { wearBlock(it) }
    val garminBlockNow = viewModel?.let { garminBlock(it) }
    val installedGarmins = garminDevices.filter { it.appInstalled }
    // Garmin Connect answered, or a watch's app status did: carry on to the
    // confirmation, or say why not.
    LaunchedEffect(awaitingGarmin, garminDevices, garminProbing) {
        if (!awaitingGarmin || chosen != null) return@LaunchedEffect
        when {
            installedGarmins.size == 1 -> { awaitingGarmin = false; chosen = CardViewModel.TransferTarget.Garmin(installedGarmins[0]) }
            installedGarmins.size > 1 -> { awaitingGarmin = false; pickingGarmin = true }
            garminDevices.isNotEmpty() && garminProbing == 0 -> { awaitingGarmin = false; kindBlock = garminBlockNow }
        }
    }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    // Closed with the hand-off still unconfirmed: it is withdrawn. A sheet
    // that goes away leaving a hand-off queued hands the card to a watch
    // nobody is looking at.
    val dismiss = {
        if (handoff == Handoff.TO_WATCH && confirmed && isPending) onCancel?.invoke(chosen)
        // A return closed on before the watch let go is called off, and the
        // card stays on the watch: two screens must not disagree on where it is.
        if (handoff == Handoff.TO_PHONE && confirmed && isPending) onCancelReturn?.invoke()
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
                handoff == Handoff.TO_WATCH && kindBlock != null -> {
                    // The kind just tapped cannot take the card: say why, and the
                    // way back to the glyphs - or, for a Garmin, the way to one.
                    val block = kindBlock!!
                    Icon(block.icon, contentDescription = null, tint = block.tint, modifier = Modifier.size(40.dp))
                    Text(block.title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                    Text(block.detail, style = MaterialTheme.typography.bodyMedium, color = Tone.secondary, textAlign = TextAlign.Center)
                    if (block.isGarmin && viewModel != null) {
                        if (block.opensStore) {
                            // The app is not on the watch: the store, then back here once it is.
                            val context = androidx.compose.ui.platform.LocalContext.current
                            Button(onClick = { viewModel.garmin.openStore(context) }, modifier = Modifier.fillMaxWidth()) {
                                Text(stringResource(R.string.garmin_install_from_store))
                            }
                        }
                        TextButton(onClick = { kindBlock = null; awaitingGarmin = true; viewModel.chooseWatch(WatchChoice.Kind.GARMIN) }) {
                            Text(stringResource(R.string.garmin_refresh))
                        }
                    }
                    Button(onClick = { kindBlock = null }) { Text(stringResource(R.string.common_back)) }
                }
                handoff == Handoff.TO_WATCH && chosen == null -> {
                    Icon(Icons.Default.Watch, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(40.dp))
                    Text(stringResource(R.string.custody_choose_watch_title), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                    Text(stringResource(R.string.custody_choose_watch_detail), style = MaterialTheme.typography.bodyMedium, color = Tone.secondary, textAlign = TextAlign.Center)
                    HorizontalDivider()
                    if (pickingGarmin) {
                        // Several Garmins with the app: by name.
                        for (device in installedGarmins) {
                            Button(onClick = { chosen = CardViewModel.TransferTarget.Garmin(device) }, modifier = Modifier.fillMaxWidth()) { Text(device.name) }
                        }
                        TextButton(onClick = { pickingGarmin = false }) { Text(stringResource(R.string.common_back)) }
                    } else {
                        // The same two glyphs as the Card screen's first card, side
                        // by side and split by a line: the glyphs are the buttons.
                        // Each answers for its kind when tapped.
                        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min)) {
                            KindGlyph(
                                { WatchMark(WatchChoice.Kind.GARMIN) },
                                if (installedGarmins.size == 1) installedGarmins[0].name else stringResource(R.string.watch_kind_garmin),
                                Modifier.weight(1f),
                            ) {
                                // A Garmin chosen at an earlier hand-off is taken
                                // straight; after the card came back the choice is
                                // forgotten and the link is asked afresh.
                                val confirmed = watchChoiceNow == WatchChoice.Kind.GARMIN
                                when {
                                    installedGarmins.size == 1 && confirmed -> chosen = CardViewModel.TransferTarget.Garmin(installedGarmins[0])
                                    installedGarmins.size > 1 && confirmed -> pickingGarmin = true
                                    garminDevices.isEmpty() || garminProbing > 0 || !confirmed -> { awaitingGarmin = true; viewModel?.chooseWatch(WatchChoice.Kind.GARMIN) }
                                    else -> kindBlock = garminBlockNow
                                }
                            }
                            VerticalDivider(Modifier.fillMaxHeight())
                            KindGlyph({ WatchMark(WatchChoice.Kind.WEAR) }, stringResource(R.string.watch_kind_wear), Modifier.weight(1f)) {
                                if (wearBlockNow != null) kindBlock = wearBlockNow else chosen = CardViewModel.TransferTarget.Wear
                            }
                        }
                        if (awaitingGarmin) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                CircularProgressIndicator(modifier = Modifier.size(16.dp))
                                Text(
                                    stringResource(if (garminDevices.isEmpty()) R.string.garmin_waiting else R.string.garmin_checking),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = Tone.secondary,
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
                    if (handoff == Handoff.TO_PHONE && holderAppGone) {
                        // The watch's app is gone, so the card can never come
                        // back through it. The server still registers the id,
                        // and that is where it is taken back from; the forced
                        // removal only once the registration has moved on.
                        Text(stringResource(R.string.custody_holder_app_gone), style = MaterialTheme.typography.bodySmall, color = Tone.orange, textAlign = TextAlign.Center)
                        if (restoreFailed) {
                            Text(stringResource(R.string.custody_restore_failed), style = MaterialTheme.typography.bodySmall, color = Tone.red, textAlign = TextAlign.Center)
                            TextButton(onClick = { onForceRemove?.invoke(); onDismiss() }) {
                                Text(stringResource(R.string.settings_force_remove), color = Tone.red)
                            }
                        } else {
                            Button(
                                onClick = {
                                    restoring = true
                                    scope.launch {
                                        val ok = onRestoreFromServer?.invoke() ?: false
                                        restoring = false
                                        if (ok) onDismiss() else restoreFailed = true
                                    }
                                },
                                enabled = !restoring,
                            ) {
                                if (restoring) CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                                else Text(stringResource(R.string.custody_restore_from_server))
                            }
                        }
                    } else if (waitedTooLong && handoff == Handoff.TO_PHONE) {
                        Text(stringResource(R.string.custody_still_waiting_force), style = MaterialTheme.typography.bodySmall, color = Tone.orange, textAlign = TextAlign.Center)
                        TextButton(onClick = { onForceRemove?.invoke(); onDismiss() }) {
                            Text(stringResource(R.string.settings_force_remove), color = Tone.red)
                        }
                    }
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
                    Text(stringResource(if (handoff == Handoff.TO_PHONE && isPending) R.string.custody_cancel_return else if (isPending) R.string.common_close else R.string.common_done))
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

/** One of the two glyphs of the watch choice: the kind's icon over its name. */
@Composable
private fun KindGlyph(mark: @Composable () -> Unit, label: String, modifier: Modifier, onClick: () -> Unit) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier.clickable(onClick = onClick).padding(vertical = 10.dp),
    ) {
        mark()
        Text(label, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary, textAlign = TextAlign.Center)
    }
}

/**
 * Whether the watch holding the card has lost the app, by a definite answer:
 * Garmin Connect's for a Garmin, the Data Layer's for a Wear OS watch.
 */
fun holderAppGone(garminReclaimPending: Boolean, garminHolderAppMissing: Boolean, wearReclaimPending: Boolean, wearPaired: Boolean, wearInstalled: Boolean): Boolean =
    if (garminReclaimPending) garminHolderAppMissing else wearReclaimPending && wearPaired && !wearInstalled
