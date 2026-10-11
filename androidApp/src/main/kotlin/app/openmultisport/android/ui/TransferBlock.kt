package app.openmultisport.android.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.PersonOff
import androidx.compose.material.icons.filled.PhonelinkErase
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.WatchOff
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.R
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.WatchChoice

/**
 * Why the card cannot be handed to the watch, or null when it can.
 *
 * One place for the precedence, shared by everything that offers the transfer:
 * Settings draws it as the section's status, the Card screen's link hands it
 * to the progress sheet, and the sheet says it out loud.
 */
data class TransferBlock(
    val title: String,
    val detail: String,
    val icon: ImageVector,
    val tint: Color,
    /** A Garmin's absence, which asking Garmin Connect again can mend. */
    val isGarmin: Boolean = false,
    /** The watch app missing from the Garmin: what mends it is the Connect IQ store. */
    val opensStore: Boolean = false,
)

/**
 * Why the card itself cannot be handed over, whatever the watch: no card
 * loaded, not set up here, the photo not accepted. Null when the card is
 * ready; which watch then takes it is the sheet's question, and each kind
 * has its own block below.
 */
@Composable
fun transferBlock(viewModel: CardViewModel): TransferBlock? {
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    // Deliberately no reachability requirement. The hand-off is delivered by
    // the Data Layer whenever the watch next connects, and custody only moves
    // when the watch confirms - so starting it with the watch asleep is safe.
    if (snapshot == null) {
        return TransferBlock(
            stringResource(R.string.transfer_block_no_card_title),
            stringResource(R.string.transfer_block_no_card_detail),
            Icons.Default.CreditCard,
            Tone.orange,
        )
    }
    if (facts.needsCardSetup) {
        return if (facts.isRegisteredElsewhere) {
            TransferBlock(
                stringResource(R.string.transfer_block_elsewhere_title),
                stringResource(R.string.transfer_block_elsewhere_detail),
                Icons.Default.PhonelinkErase,
                Tone.red,
            )
        } else {
            TransferBlock(
                stringResource(R.string.transfer_block_not_set_up_title),
                stringResource(R.string.transfer_block_not_set_up_detail),
                Icons.Default.CreditCard,
                Tone.orange,
            )
        }
    }
    // The watch is stricter than the phone on purpose: it draws no code until
    // the photo is verified, because a wrist at a turnstile has no face to
    // show and nothing to argue with.
    if (facts.isPhotoRejected) {
        return TransferBlock(
            stringResource(R.string.transfer_block_photo_rejected_title),
            stringResource(R.string.transfer_block_photo_rejected_detail),
            Icons.Default.PersonOff,
            Tone.red,
        )
    }
    if (facts.isPhotoUnvalidated) {
        return TransferBlock(
            stringResource(R.string.transfer_block_photo_pending_title),
            stringResource(R.string.transfer_block_photo_pending_detail),
            Icons.Default.Schedule,
            Tone.orange,
        )
    }
    return null
}

/** Why the Wear OS watch cannot take the card, or null when it can. */
@Composable
fun wearBlock(viewModel: CardViewModel): TransferBlock? {
    val hasActivated by viewModel.link.hasActivatedSession.collectAsStateWithLifecycle()
    val isPaired by viewModel.link.isWatchPaired.collectAsStateWithLifecycle()
    val isInstalled by viewModel.link.isWatchAppInstalled.collectAsStateWithLifecycle()
    if (!hasActivated || !isPaired) {
        return TransferBlock(
            stringResource(R.string.transfer_block_no_watch_title),
            stringResource(R.string.transfer_block_no_watch_detail),
            Icons.Default.WatchOff,
            Tone.secondary,
        )
    }
    if (!isInstalled) {
        return TransferBlock(
            stringResource(R.string.transfer_block_no_app_title),
            stringResource(R.string.transfer_block_no_app_detail),
            Icons.Default.WatchOff,
            Tone.orange,
        )
    }
    return null
}

/**
 * Why no Garmin can take the card, or null when one can. Null too while a
 * watch's app status is still being asked for: not known is not no.
 */
@Composable
fun garminBlock(viewModel: CardViewModel): TransferBlock? {
    val devices by viewModel.garmin.devices.collectAsStateWithLifecycle()
    val probing by viewModel.garmin.probing.collectAsStateWithLifecycle()
    if (devices.any { it.appInstalled } || probing > 0) return null
    return if (devices.isEmpty()) {
        TransferBlock(
            stringResource(R.string.transfer_block_no_garmin_title),
            stringResource(R.string.transfer_block_no_garmin_detail),
            Icons.Default.WatchOff,
            Tone.secondary,
            isGarmin = true,
        )
    } else {
        TransferBlock(
            stringResource(R.string.transfer_block_garmin_no_app_title),
            stringResource(R.string.transfer_block_garmin_no_app_detail),
            Icons.Default.WatchOff,
            Tone.orange,
            isGarmin = true,
            opensStore = true,
        )
    }
}

/** The block for one kind of watch, for Settings' status line. */
@Composable
fun kindBlock(viewModel: CardViewModel, kind: WatchChoice.Kind?): TransferBlock? {
    val wear = wearBlock(viewModel)
    val garmin = garminBlock(viewModel)
    return when (kind) {
        WatchChoice.Kind.WEAR -> wear
        WatchChoice.Kind.GARMIN -> garmin
        // No choice yet: blocked only with no watch of any kind to hand to.
        null -> if (wear == null || garmin == null) null else TransferBlock(
            stringResource(R.string.transfer_block_no_watch_title),
            stringResource(R.string.transfer_block_no_watch_any_detail),
            Icons.Default.WatchOff,
            Tone.secondary,
        )
    }
}
