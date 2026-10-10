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
)

@Composable
fun transferBlock(viewModel: CardViewModel): TransferBlock? {
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val hasActivated by viewModel.link.hasActivatedSession.collectAsStateWithLifecycle()
    val isPaired by viewModel.link.isWatchPaired.collectAsStateWithLifecycle()
    val isInstalled by viewModel.link.isWatchAppInstalled.collectAsStateWithLifecycle()
    val garminDevices by viewModel.garmin.devices.collectAsStateWithLifecycle()
    val choice by viewModel.watchChoice.collectAsStateWithLifecycle()

    // The member's choice of watch decides which absence counts.
    if (choice == WatchChoice.Kind.GARMIN && garminDevices.none { it.appInstalled }) {
        return if (garminDevices.isEmpty()) {
            TransferBlock(
                stringResource(R.string.transfer_block_no_garmin_title),
                stringResource(R.string.transfer_block_no_garmin_detail),
                Icons.Default.WatchOff,
                Tone.secondary,
            )
        } else {
            TransferBlock(
                stringResource(R.string.transfer_block_garmin_no_app_title),
                stringResource(R.string.transfer_block_garmin_no_app_detail),
                Icons.Default.WatchOff,
                Tone.orange,
            )
        }
    }
    // A Garmin with the watch app is a watch too, unless the member chose
    // Wear OS: the blocks below only apply with no watch to hand the card to.
    val hasGarmin = choice != WatchChoice.Kind.WEAR && garminDevices.any { it.appInstalled }
    if (choice != WatchChoice.Kind.GARMIN && !isInstalled && !hasGarmin) {
        // "Paired but no app" and "no watch at all" are two sentences.
        if (!hasActivated || !isPaired) {
            return TransferBlock(
                stringResource(R.string.transfer_block_no_watch_title),
                stringResource(if (choice == WatchChoice.Kind.WEAR) R.string.transfer_block_no_watch_detail else R.string.transfer_block_no_watch_any_detail),
                Icons.Default.WatchOff,
                Tone.secondary,
            )
        }
        return TransferBlock(
            stringResource(R.string.transfer_block_no_app_title),
            stringResource(R.string.transfer_block_no_app_detail),
            Icons.Default.WatchOff,
            Tone.orange,
        )
    }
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
