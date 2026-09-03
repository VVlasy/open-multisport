package app.openmultisport.android.ui

import android.graphics.Bitmap
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.HelpOutline
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.R
import kotlinx.coroutines.launch

/** The Change photo screen, as a full-screen modal over whichever tab opened it. */
@Composable
fun PhotoChangeDialog(viewModel: CardViewModel, onDismiss: () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false),
    ) {
        PhotoChangeScreen(viewModel, onDismiss)
    }
}

/**
 * ⚠️ Spends one of the account's finite photo-change slots and puts the card
 * back in review. Everything except the final submit is read-only or local;
 * the image bytes never leave the device.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PhotoChangeScreen(viewModel: CardViewModel, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    var photo by remember { mutableStateOf<Bitmap?>(null) }
    var isCheckingLimit by remember { mutableStateOf(true) }
    var limitStatus by remember { mutableStateOf("UNKNOWN") }
    var isSubmitting by remember { mutableStateOf(false) }
    var showConfirmation by remember { mutableStateOf(false) }
    var submitResult by remember { mutableStateOf<String?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    val faceResult = rememberFaceCheck(photo)
    val picker = rememberPhotoPicker(onPicked = { photo = it; errorMessage = null }, onError = { errorMessage = it })
    val chooseFirst = stringResource(R.string.photo_choose_first)
    val setUpFirst = stringResource(R.string.photo_set_up_first)

    LaunchedEffect(Unit) {
        isCheckingLimit = true
        limitStatus = viewModel.photoChangeLimit()
        isCheckingLimit = false
    }

    fun submit() {
        // The request carries only the installation id, so submitting without
        // a chosen photo is the "bogus empty call" - and a card with no
        // virtual access has no installation id to submit at all.
        val chosen = photo
        if (chosen == null) {
            errorMessage = chooseFirst
            return
        }
        if (facts.needsCardSetup) {
            errorMessage = setUpFirst
            return
        }
        isSubmitting = true
        errorMessage = null
        submitResult = null
        scope.launch {
            val result = viewModel.submitPhotoChange(chosen)
            submitResult = result
            isSubmitting = false
            // Done means done: the screen closes and the card page shows the
            // pending banner. Failures keep it open, error visible.
            if (result == "OK") onDismiss()
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.change_photo)) },
                navigationIcon = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_cancel)) } },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            SettingsSection(
                title = stringResource(R.string.photo_status),
                footer = stringResource(R.string.photo_change_footer),
                footerColor = Tone.orange,
            ) {
                if (isCheckingLimit) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(vertical = 8.dp)) {
                        CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                        Text(stringResource(R.string.photo_checking_eligibility), color = Tone.secondary)
                    }
                } else {
                    when (limitStatus) {
                        "OK" -> ResultLine(Icons.Default.CheckCircle, stringResource(R.string.photo_change_available), Tone.green)
                        "LIMIT_EXCEEDED" -> ResultLine(Icons.Default.Cancel, stringResource(R.string.photo_limit_exceeded), Tone.red)
                        "TEMPORARY_PROBLEM" -> ResultLine(Icons.Default.Warning, stringResource(R.string.photo_temporary_problem), Tone.orange)
                        else -> ResultLine(Icons.Default.HelpOutline, stringResource(R.string.photo_could_not_check), Tone.secondary)
                    }
                }
            }

            if (limitStatus == "OK") {
                SettingsSection(title = stringResource(R.string.photo_choose_title)) {
                    Spacer(Modifier.height(6.dp))
                    PhotoCaptureBlock(photo, faceResult, picker)
                    Spacer(Modifier.height(6.dp))
                }
                if (photo != null) {
                    // Not blocked on the face check: it is advisory everywhere
                    // else, and the reader is a human reviewer.
                    Button(onClick = { showConfirmation = true }, enabled = !isSubmitting, modifier = Modifier.fillMaxWidth()) {
                        if (isSubmitting) {
                            CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                        } else {
                            Text(stringResource(R.string.photo_use_this))
                        }
                    }
                }
            }

            submitResult?.let { result ->
                SettingsSection(title = stringResource(R.string.photo_result)) {
                    when (result) {
                        "OK" -> ResultLine(Icons.Default.CheckCircle, stringResource(R.string.photo_result_ok), Tone.green)
                        "LIMIT_EXCEEDED" -> ResultLine(Icons.Default.Cancel, stringResource(R.string.photo_result_limit), Tone.red)
                        "INVALID_REQUEST" -> ResultLine(Icons.Default.Cancel, stringResource(R.string.photo_result_invalid), Tone.red)
                        "TEMPORARY_PROBLEM" -> ResultLine(Icons.Default.Warning, stringResource(R.string.photo_result_temporary), Tone.orange)
                        else -> ResultLine(Icons.Default.HelpOutline, stringResource(R.string.photo_result_unknown, result), Tone.secondary)
                    }
                }
            }

            errorMessage?.let {
                Text(it, color = Tone.red, style = MaterialTheme.typography.bodyMedium)
            }
        }
    }

    // A decision that cannot be undone reads best as a centred dialog.
    if (showConfirmation) {
        AlertDialog(
            onDismissRequest = { showConfirmation = false },
            title = { Text(stringResource(R.string.photo_confirm_title)) },
            text = { Text(stringResource(R.string.photo_confirm_detail)) },
            confirmButton = {
                TextButton(onClick = { showConfirmation = false; submit() }) { Text(stringResource(R.string.photo_use_this)) }
            },
            dismissButton = {
                TextButton(onClick = { showConfirmation = false }) { Text(stringResource(R.string.common_cancel)) }
            },
        )
    }
}

@Composable
private fun ResultLine(icon: ImageVector, text: String, tint: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(vertical = 8.dp)) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
        Text(text, color = tint, style = MaterialTheme.typography.bodyMedium)
        Spacer(Modifier.width(2.dp))
    }
}
