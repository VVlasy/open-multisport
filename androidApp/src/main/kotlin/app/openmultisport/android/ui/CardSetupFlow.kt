package app.openmultisport.android.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.CoreEnvironment
import app.openmultisport.android.ProviderChoice
import app.openmultisport.core.provider.demo.DemoBackend
import kotlinx.coroutines.launch

/**
 * MultiSport's real virtual-card setup, so THIS device becomes the registered
 * one: SMS verification → photo (optional) → AssignVirtualAccess.
 *
 * ⚠️ [MUTATES THE REAL ACCOUNT] against the MultiSport backend it moves the
 * card's virtual-access registration onto this device, which stops the official
 * app showing its QR until it is set up there again, and sends a real SMS.
 * Submitting a photo additionally spends a verification slot and puts the card
 * back in review - which is why this app lets that step be skipped, though the
 * official one does not: it always takes a picture during setup, and reaches
 * AssignVirtualAccess only after SubmitPhotoChange was accepted.
 *
 * The step machine mirrors the iOS `CardSetupScreen` stage for stage; the call
 * ordering itself lives in the core (`finishCardSetup`) so the two cannot drift.
 */
@Composable
fun CardSetupFlow(viewModel: CardViewModel, onDone: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val isDemo = remember { CoreEnvironment.providerChoice(context) == ProviderChoice.DEMO }

    var step by remember { mutableStateOf(Step.INTRO) }
    var phoneNumber by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var privacyAccepted by remember { mutableStateOf(false) }
    var marketingAccepted by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var photo by remember { mutableStateOf<Bitmap?>(null) }
    var photoOutcome by remember { mutableStateOf<String?>(null) }

    val pickPhoto = rememberLauncherForActivityResult(
        ActivityResultContracts.PickVisualMedia()
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        photo = runCatching {
            context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) }
        }.getOrNull()
        if (photo == null) message = "Could not load the selected image."
    }

    fun finish(submitPhoto: Boolean) {
        message = null
        step = Step.WORKING
        scope.launch {
            val outcome = viewModel.finishSetup(if (submitPhoto) photo else null)
            when {
                outcome.isSuccess -> {
                    photoOutcome = outcome.photoStatus
                    step = Step.DONE
                }
                // The card has not moved and nothing is broken - the photo is
                // the only thing in the way, so stay on the step that fixes it.
                outcome.blockedByPhoto -> {
                    message = "The photo wasn't accepted (${outcome.photoStatus}), so the " +
                        "card was left where it is. Try another photo, or finish without one."
                    step = Step.PHOTO
                }
                outcome.assignStatus == "INSTALLATION_NOT_ACTIVE" -> {
                    message = "The device registration didn't take. Try the whole flow again."
                    step = Step.FAILED
                }
                else -> {
                    message = "Couldn't move the card to this device (${outcome.assignStatus})."
                    step = Step.FAILED
                }
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Text("Set up card", style = MaterialTheme.typography.headlineSmall)

        when (step) {
            Step.INTRO -> {
                Text(
                    if (isDemo) {
                        "The demo backend stands in for MultiSport here: no SMS is sent, any " +
                            "phone number is accepted, and the code is ${DemoBackend.SMS_CODE}."
                    } else {
                        "This moves your MultiSport virtual card onto THIS device. Your official " +
                            "MultiSport app will stop showing its QR until you set it up there " +
                            "again. You'll get a real SMS with a code. The photo step is optional."
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    color = if (isDemo) MaterialTheme.colorScheme.onSurfaceVariant
                    else MaterialTheme.colorScheme.error,
                )
                Button(onClick = { step = Step.PHONE }, modifier = Modifier.fillMaxWidth()) {
                    Text("Continue")
                }
            }

            Step.PHONE -> {
                OutlinedTextField(
                    value = phoneNumber,
                    onValueChange = { phoneNumber = it },
                    label = { Text("Your MultiSport phone number") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                CheckRow("I accept the privacy policy", privacyAccepted) { privacyAccepted = it }
                CheckRow("Marketing messages (optional)", marketingAccepted) { marketingAccepted = it }
                Button(
                    onClick = {
                        message = null
                        step = Step.WORKING
                        scope.launch {
                            when (val status = viewModel.requestSmsCode(
                                phoneNumber, privacyAccepted, marketingAccepted,
                            )) {
                                "OK" -> step = Step.CODE
                                else -> {
                                    message = smsMessage(status)
                                    step = Step.PHONE
                                }
                            }
                        }
                    },
                    enabled = phoneNumber.isNotBlank() && privacyAccepted,
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("Send SMS code") }
            }

            Step.CODE -> {
                OutlinedTextField(
                    value = code,
                    onValueChange = { code = it },
                    label = { Text(if (isDemo) "Demo code" else "Code from the SMS") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (isDemo) {
                    Text(
                        "The demo code is ${DemoBackend.SMS_CODE}.",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                Button(
                    onClick = {
                        val digits = code.trim().toIntOrNull()
                        if (digits == null) {
                            message = "The code must be digits."
                            return@Button
                        }
                        message = null
                        step = Step.WORKING
                        scope.launch {
                            when (val status = viewModel.confirmSmsCode(phoneNumber, digits)) {
                                "OK" -> step = Step.PHOTO
                                else -> {
                                    message = confirmMessage(status)
                                    step = Step.CODE
                                }
                            }
                        }
                    },
                    enabled = code.isNotBlank(),
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("Confirm code") }
            }

            Step.PHOTO -> {
                Text(
                    "A new photo spends one of your limited photo-change slots and puts the " +
                        "card back in review until it is approved. Finishing without one keeps " +
                        "the photo the card already has — the official app always takes a " +
                        "picture here, so this path is this app's own.",
                    style = MaterialTheme.typography.bodySmall,
                )
                OutlinedButton(
                    onClick = {
                        pickPhoto.launch(
                            PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
                        )
                    },
                    modifier = Modifier.fillMaxWidth(),
                ) { Text(if (photo == null) "Choose a photo" else "Choose a different photo") }

                photo?.let { picked ->
                    Image(
                        bitmap = picked.asImageBitmap(),
                        contentDescription = "Chosen photo",
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 280.dp)
                            .clip(RoundedCornerShape(12.dp)),
                    )
                }

                Button(
                    onClick = { finish(submitPhoto = true) },
                    enabled = photo != null,
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("Use this photo and finish") }
                OutlinedButton(
                    onClick = { finish(submitPhoto = false) },
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("Finish without a photo") }
            }

            Step.WORKING -> Column(
                Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                CircularProgressIndicator()
                Text("Working…", style = MaterialTheme.typography.bodySmall)
            }

            Step.DONE -> {
                Text(
                    "Card activated on this device",
                    style = MaterialTheme.typography.titleMedium,
                )
                // A photo that failed never gets here: it stops the card moving,
                // so the run goes back to the photo step instead of finishing.
                if (photoOutcome != null) {
                    Text(
                        "Photo submitted — the card is in review.",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                Button(onClick = onDone, modifier = Modifier.fillMaxWidth()) { Text("Done") }
            }

            Step.FAILED -> {
                Text(
                    message ?: "Setup failed",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.error,
                    textAlign = TextAlign.Start,
                )
                Button(
                    onClick = { message = null; step = Step.PHONE },
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("Try again") }
            }
        }

        if (step != Step.FAILED) {
            message?.let {
                Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            }
        }

        // Not "Cancel", and not offered once the card is here - at that point
        // it would undo the thing that just succeeded. Backing out of setup in
        // generate mode otherwise leaves an account signed in on a device that
        // holds no card, whose only screen is "the card is on another device":
        // a dead end that reads as a fault. Signing out drops the minted id and
        // the session together, so the next sign-in starts clean.
        if (step != Step.DONE) {
            TextButton(
                onClick = { viewModel.signOut(); onDone() },
                enabled = step != Step.WORKING,
                colors = ButtonDefaults.textButtonColors(
                    contentColor = MaterialTheme.colorScheme.error,
                ),
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Cancel setup") }
        }
    }
}

private enum class Step { INTRO, PHONE, CODE, PHOTO, WORKING, DONE, FAILED }

@Composable
private fun CheckRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Checkbox(checked = checked, onCheckedChange = onChange)
        Text(label, style = MaterialTheme.typography.bodyMedium)
    }
}

private fun smsMessage(status: String) = when (status) {
    "INVALID_PHONE" -> "That phone number wasn't accepted."
    "USER_SMS_LIMIT" -> "Too many SMS requests — try again later."
    "DEVICE_LIMIT_EXCEEDED" -> "Device assignment limit reached for this account."
    "TEMPORARY_PROBLEM" -> "Temporary problem — try again."
    else -> "Couldn't send the code ($status)."
}

private fun confirmMessage(status: String) = when (status) {
    "INVALID_CODE" -> "That code was wrong. Check the SMS and try again."
    "INVALID_PHONE" -> "That phone number wasn't accepted."
    "PHONE_ON_OTHER_ACCOUNT" -> "That number is tied to a different account."
    "DEVICE_LIMIT_EXCEEDED" -> "Device assignment limit reached for this account."
    "TEMPORARY_PROBLEM" -> "Temporary problem — try again."
    else -> "Couldn't confirm the code ($status)."
}
