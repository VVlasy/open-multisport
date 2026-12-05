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

/**
 * Why a watch cannot show the code, or null when it can.
 *
 * Every watch with the app mirrors this phone's card, so there is nothing to
 * hand over; this is only the precedence of the reasons it would show nothing.
 * Settings draws it as the watch section's status.
 */
data class WatchBlock(
    val title: String,
    val detail: String,
    val icon: ImageVector,
    val tint: Color,
)

@Composable
fun watchBlock(viewModel: CardViewModel): WatchBlock? {
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val hasActivated by viewModel.link.hasActivatedSession.collectAsStateWithLifecycle()
    val isPaired by viewModel.link.isWatchPaired.collectAsStateWithLifecycle()
    val isInstalled by viewModel.link.isWatchAppInstalled.collectAsStateWithLifecycle()

    if (!isInstalled) {
        // "Paired but no app" and "no watch at all" are two sentences.
        if (!hasActivated || !isPaired) {
            return WatchBlock(
                stringResource(R.string.watch_block_no_watch_title),
                stringResource(R.string.watch_block_no_watch_detail),
                Icons.Default.WatchOff,
                Tone.secondary,
            )
        }
        return WatchBlock(
            stringResource(R.string.watch_block_no_app_title),
            stringResource(R.string.watch_block_no_app_detail),
            Icons.Default.WatchOff,
            Tone.orange,
        )
    }
    // Deliberately no reachability requirement: the card reaches the watch
    // through the Data Layer whenever it next connects.
    if (snapshot == null) {
        return WatchBlock(
            stringResource(R.string.watch_block_no_card_title),
            stringResource(R.string.watch_block_no_card_detail),
            Icons.Default.CreditCard,
            Tone.orange,
        )
    }
    if (facts.needsCardSetup) {
        return if (facts.isRegisteredElsewhere) {
            WatchBlock(
                stringResource(R.string.watch_block_elsewhere_title),
                stringResource(R.string.watch_block_elsewhere_detail),
                Icons.Default.PhonelinkErase,
                Tone.red,
            )
        } else {
            WatchBlock(
                stringResource(R.string.watch_block_not_set_up_title),
                stringResource(R.string.watch_block_not_set_up_detail),
                Icons.Default.CreditCard,
                Tone.orange,
            )
        }
    }
    // The watch is stricter than the phone on purpose: it draws no code until
    // the photo is verified, because a wrist at a turnstile has no face to
    // show and nothing to argue with.
    if (facts.isPhotoRejected) {
        return WatchBlock(
            stringResource(R.string.watch_block_photo_rejected_title),
            stringResource(R.string.watch_block_photo_rejected_detail),
            Icons.Default.PersonOff,
            Tone.red,
        )
    }
    if (facts.isPhotoUnvalidated) {
        return WatchBlock(
            stringResource(R.string.watch_block_photo_pending_title),
            stringResource(R.string.watch_block_photo_pending_detail),
            Icons.Default.Schedule,
            Tone.orange,
        )
    }
    return null
}
