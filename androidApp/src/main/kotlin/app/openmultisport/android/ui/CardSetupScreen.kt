package app.openmultisport.android.ui

import android.content.Intent
import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.OpenInNew
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.CoreEnvironment
import app.openmultisport.android.ProviderChoice
import app.openmultisport.android.R
import app.openmultisport.core.provider.demo.DemoBackend
import kotlinx.coroutines.launch

/** The setup wizard, as a full-screen modal that cannot be swiped away. */
@Composable
fun CardSetupDialog(viewModel: CardViewModel, onDismiss: () -> Unit) {
    Dialog(
        onDismissRequest = {},
        properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnBackPress = false, dismissOnClickOutside = false),
    ) {
        CardSetupScreen(viewModel, onDismiss)
    }
}

private enum class Stage { INTRO, PHONE, CODE, PHOTO, DONE, FAILED }

/**
 * Runs MultiSport's real virtual-card setup so THIS device becomes the
 * registered one: SMS verification → photo → AssignVirtualAccess.
 *
 * ⚠️ [MUTATES THE REAL ACCOUNT] It moves the card's virtual-access registration
 * onto this device's generated id, which stops the official app from showing
 * its QR until it is set up there again, and sends a real SMS. The photo is
 * part of the run, as it is in the official app: it spends a server-side
 * verification slot and leaves the card unverified until someone at reception
 * looks at it.
 *
 * Drawn as one screen: the card at the top completes as the flow goes, the
 * three steps under it collapse to a tick with their answer once done, and
 * the one filled button stays pinned at the bottom throughout.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CardSetupScreen(viewModel: CardViewModel, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()

    var stage by remember { mutableStateOf(Stage.INTRO) }
    var isBusy by remember { mutableStateOf(false) }
    var phoneNumber by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var privacyAccepted by remember { mutableStateOf(false) }
    var marketingAccepted by remember { mutableStateOf(false) }
    /** The error belonging to the open step, shown under its input. */
    var message by remember { mutableStateOf<String?>(null) }
    var photo by remember { mutableStateOf<Bitmap?>(null) }
    /** Whether the card was on no device when this screen opened. Sampled once: finishing flips the live answer. */
    val openedUnregistered = remember { facts.isCardUnregistered }
    val faceResult = rememberFaceCheck(photo)
    val picker = rememberPhotoPicker(onPicked = { photo = it; message = null }, onError = { message = it })

    val isDemo = facts.providerChoice == ProviderChoice.DEMO
    /** Demo underneath, but presented as production - App Review's path. */
    val showsDemoHints = isDemo && !facts.isReviewMode
    val region = CoreEnvironment.currentRegion(context)

    // Every step change goes through here so the strings below stay simple.
    fun advance(next: Stage) { stage = next }

    val msgInvalidPhone = stringResource(R.string.setup_err_invalid_phone)
    val msgSmsLimit = stringResource(R.string.setup_err_sms_limit)
    val msgDeviceLimit = stringResource(R.string.setup_err_device_limit)
    val msgTemporary = stringResource(R.string.setup_err_temporary)
    val msgCouldNotSend = stringResource(R.string.setup_err_could_not_send)
    val msgCodeDigits = stringResource(R.string.setup_err_code_digits)
    val msgWrongCode = stringResource(R.string.setup_err_wrong_code)
    val msgOtherAccount = stringResource(R.string.setup_err_other_account)
    val msgCouldNotConfirm = stringResource(R.string.setup_err_could_not_confirm)
    val msgCouldNotFinish = stringResource(R.string.setup_err_could_not_finish)
    val msgPhotoRefused = stringResource(R.string.setup_err_photo_refused)
    val msgRegistrationFailed = stringResource(R.string.setup_err_registration)
    val msgCouldNotMove = stringResource(R.string.setup_err_could_not_move)

    fun sendSms() {
        message = null
        isBusy = true
        scope.launch {
            val status = viewModel.requestSmsCode(phoneNumber, privacyAccepted, marketingAccepted)
            isBusy = false
            when (status) {
                "OK" -> advance(Stage.CODE)
                "INVALID_PHONE" -> message = msgInvalidPhone
                "USER_SMS_LIMIT" -> message = msgSmsLimit
                "DEVICE_LIMIT_EXCEEDED" -> message = msgDeviceLimit
                "TEMPORARY_PROBLEM" -> message = msgTemporary
                else -> message = msgCouldNotSend.format(status)
            }
        }
    }

    /**
     * Registers this device against the account. Registering the installation
     * here may already retire the one the account held before - the server
     * does not say - so the warning is on screen from this step onward.
     */
    fun confirm() {
        message = null
        val digits = code.trim().toIntOrNull()
        if (digits == null) {
            message = msgCodeDigits
            return
        }
        isBusy = true
        scope.launch {
            val confirmed = viewModel.confirmSmsCode(phoneNumber, digits)
            isBusy = false
            when (confirmed) {
                "OK" -> advance(Stage.PHOTO)
                "INVALID_CODE" -> message = msgWrongCode
                "INVALID_PHONE" -> message = msgInvalidPhone
                "PHONE_ON_OTHER_ACCOUNT" -> message = msgOtherAccount
                "DEVICE_LIMIT_EXCEEDED" -> message = msgDeviceLimit
                "TEMPORARY_PROBLEM" -> message = msgTemporary
                // Anything else is the app admitting it does not know. Worth
                // showing verbatim, because a confirmation code is spent on
                // the attempt whatever the outcome.
                else -> message = msgCouldNotConfirm.format(confirmed)
            }
        }
    }

    /** The photo record then the call that moves the card, in that order and in the core. */
    fun finish() {
        message = null
        isBusy = true
        scope.launch {
            val outcome = runCatching { viewModel.finishSetup(photo, submitPhoto = true) }.getOrNull()
            isBusy = false
            if (outcome == null) {
                message = msgCouldNotFinish
                return@launch
            }
            if (!outcome.isSuccess) {
                if (outcome.blockedByPhoto) {
                    // The card has not moved and nothing is broken - the photo
                    // is the only thing in the way, so stay on the step that fixes it.
                    message = msgPhotoRefused.format(outcome.photoStatus ?: "UNKNOWN")
                    return@launch
                }
                message = if (outcome.assignStatus == "INSTALLATION_NOT_ACTIVE") msgRegistrationFailed
                else msgCouldNotMove.format(outcome.assignStatus)
                advance(Stage.FAILED)
                return@launch
            }
            advance(Stage.DONE)
        }
    }

    /**
     * Leaves the app somewhere a person can act. Only signs out when backing
     * out would actually strand the account: with the card on another device
     * this one has minted an id the account does not hold, and the only
     * screen left says so. With the card registered nowhere, "set up your
     * card" is a perfectly good place to land.
     */
    fun cancelSetup() {
        if (!facts.isCardUnregistered) viewModel.signOut()
        onDismiss()
    }

    BackHandler(enabled = stage != Stage.DONE && !isBusy) { cancelSetup() }

    fun state(of: Stage, answer: String? = null): SetupStepState = when {
        stage == Stage.FAILED -> if (of == Stage.PHONE) SetupStepState.Failed else SetupStepState.Waiting
        stage == Stage.DONE || stage.ordinal > of.ordinal -> SetupStepState.Done(answer)
        stage == of -> SetupStepState.Active
        else -> SetupStepState.Waiting
    }

    val heroName = if (stage.ordinal >= Stage.PHOTO.ordinal) snapshot?.card?.holderName ?: snapshot?.member?.displayName else null
    val heroSubtitle = snapshot?.let { listOfNotNull(it.card.planName, it.card.displayNumber).joinToString(" · ") }?.takeIf { it.isNotEmpty() }
    val heroChip = when (stage) {
        Stage.DONE -> stringResource(R.string.setup_chip_here)
        Stage.PHOTO -> stringResource(R.string.setup_chip_photo_needed)
        Stage.FAILED -> stringResource(R.string.setup_chip_not_set_up)
        else -> stringResource(R.string.setup_chip_not_here)
    }
    val heroTint = when (stage) {
        Stage.DONE -> Tone.green
        Stage.PHOTO -> MaterialTheme.colorScheme.primary
        Stage.FAILED -> Tone.red
        else -> Tone.secondary
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(if (stage == Stage.DONE) R.string.setup_title_done else R.string.setup_title)) },
                navigationIcon = {
                    // Not offered once the card is here: at that point the
                    // button would undo the thing that just succeeded. Red only
                    // when backing out costs something.
                    if (stage != Stage.DONE) {
                        TextButton(onClick = ::cancelSetup, enabled = !isBusy) {
                            Text(
                                stringResource(if (facts.isCardUnregistered) R.string.common_cancel else R.string.setup_cancel),
                                color = if (facts.isCardUnregistered) MaterialTheme.colorScheme.primary else Tone.red,
                            )
                        }
                    }
                },
            )
        },
        bottomBar = {
            Column(
                Modifier
                    .fillMaxWidth()
                    .background(MaterialTheme.colorScheme.surfaceContainer)
                    .padding(horizontal = 20.dp, vertical = 12.dp)
                    .imePadding(),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                when (stage) {
                    Stage.INTRO -> SetupPrimaryButton(stringResource(R.string.setup_start), busy = isBusy) { advance(Stage.PHONE) }
                    Stage.PHONE -> {
                        SetupPrimaryButton(
                            stringResource(R.string.setup_send_code),
                            busy = isBusy,
                            disabled = phoneNumber.isEmpty() || !privacyAccepted,
                            onClick = ::sendSms,
                        )
                        Caption(stringResource(if (facts.isReviewMode) R.string.setup_caption_code_required else R.string.setup_caption_real_sms))
                    }
                    Stage.CODE -> SetupPrimaryButton(stringResource(R.string.setup_confirm), busy = isBusy, disabled = code.isEmpty(), onClick = ::confirm)
                    Stage.PHOTO -> {
                        SetupPrimaryButton(stringResource(R.string.setup_finish), busy = isBusy, disabled = photo == null, onClick = ::finish)
                        if (photo == null) Caption(stringResource(R.string.setup_caption_photo_required))
                    }
                    Stage.DONE -> SetupPrimaryButton(stringResource(R.string.common_done)) { onDismiss() }
                    Stage.FAILED -> SetupPrimaryButton(stringResource(R.string.setup_start_again)) {
                        message = null
                        code = ""
                        advance(Stage.PHONE)
                    }
                }
            }
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            SetupCardHero(
                name = heroName,
                subtitle = heroSubtitle,
                photo = if (stage == Stage.DONE) photo else null,
                chip = heroChip,
                chipTint = heroTint,
                isSealed = stage == Stage.DONE,
            )

            if (stage == Stage.DONE) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.fillMaxWidth().padding(top = 6.dp)) {
                    Text(stringResource(R.string.setup_done_title), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                    Text(stringResource(R.string.setup_done_detail), style = MaterialTheme.typography.bodyMedium, color = Tone.secondary)
                }
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(MaterialTheme.colorScheme.surfaceContainer),
                ) {
                    OutcomeRow(Icons.Default.CheckCircle, Tone.green, stringResource(R.string.setup_outcome_card_here), null)
                    SetupStepDivider()
                    OutcomeRow(Icons.Default.Schedule, Tone.orange, stringResource(R.string.setup_outcome_photo), stringResource(R.string.setup_outcome_photo_detail))
                }
            } else {
                SetupStepList {
                    SetupStep(
                        title = stringResource(R.string.setup_step_phone),
                        detail = if (stage == Stage.INTRO) stringResource(R.string.setup_step_phone_detail) else null,
                        state = state(Stage.PHONE, phoneNumber),
                    ) {
                        // The example prefix is the chosen region's, not Czechia's.
                        OutlinedTextField(
                            value = phoneNumber,
                            onValueChange = { phoneNumber = it },
                            placeholder = { Text("+${region?.diallingCode ?: "420"} …") },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        ToggleRow(stringResource(R.string.setup_privacy), privacyAccepted) { privacyAccepted = it }
                        // The document being accepted, one tap away - a consent
                        // toggle with nothing to read is a signature on a blank page.
                        region?.termsUrl?.takeIf { it.isNotEmpty() }?.let { url ->
                            Row(
                                Modifier.fillMaxWidth().clickable { context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri())) },
                                horizontalArrangement = Arrangement.End,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(Icons.Default.OpenInNew, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(12.dp))
                                Spacer(Modifier.width(4.dp))
                                Text(stringResource(R.string.setup_terms), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
                            }
                        }
                        ToggleRow(stringResource(R.string.setup_marketing), marketingAccepted, muted = true) { marketingAccepted = it }
                        InlineMessage(message)
                    }
                    SetupStepDivider()
                    SetupStep(
                        title = stringResource(R.string.setup_step_code),
                        detail = if (stage == Stage.INTRO) stringResource(R.string.setup_step_code_detail) else null,
                        state = state(Stage.CODE, stringResource(R.string.setup_verified)),
                    ) {
                        // One field rather than a row of boxes: boxes look
                        // tidier and break the SMS autofill this step exists to be filled by.
                        OutlinedTextField(
                            value = code,
                            onValueChange = { code = it },
                            placeholder = { Text(stringResource(R.string.setup_code_placeholder)) },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                            textStyle = MaterialTheme.typography.headlineSmall.copy(textAlign = TextAlign.Center),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Text(
                            when {
                                showsDemoHints -> stringResource(R.string.setup_demo_code_is, DemoBackend.SMS_CODE.toString())
                                facts.isReviewMode -> stringResource(R.string.setup_review_code_hint)
                                else -> stringResource(R.string.setup_sent_to, phoneNumber)
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = Tone.secondary,
                        )
                        InlineMessage(message)
                    }
                    SetupStepDivider()
                    SetupStep(
                        title = stringResource(R.string.setup_step_photo),
                        detail = if (stage == Stage.INTRO) stringResource(R.string.setup_step_photo_detail) else null,
                        state = state(Stage.PHOTO, stringResource(R.string.setup_uploaded)),
                    ) {
                        val currentPhoto = photo
                        if (currentPhoto != null) {
                            Row(horizontalArrangement = Arrangement.spacedBy(13.dp), verticalAlignment = Alignment.Top) {
                                Image(
                                    currentPhoto.asImageBitmap(),
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.size(78.dp).clip(RoundedCornerShape(14.dp)),
                                )
                                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    FaceCheckLabel(faceResult)
                                    Text(stringResource(R.string.setup_photo_becomes_card), style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
                                }
                            }
                        } else {
                            Text(stringResource(R.string.setup_photo_hint), style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
                        }
                        PhotoSourceButtons(picker, hasPhoto = currentPhoto != null)
                        InlineMessage(message)
                    }
                }

                // On the intro, so it can be declined before an SMS is spent,
                // and then on every step from the code onward - but only when
                // there is a card somewhere to move.
                when {
                    showsDemoHints -> if (stage == Stage.INTRO) {
                        SetupCallout(
                            lead = stringResource(R.string.setup_callout_demo_lead),
                            body = stringResource(R.string.setup_callout_demo_body, DemoBackend.SMS_CODE.toString()),
                            icon = Icons.Default.Info,
                            tint = MaterialTheme.colorScheme.primary,
                        )
                    }
                    openedUnregistered -> if (stage == Stage.INTRO) {
                        // Nothing to take away from anywhere, so nothing to warn about.
                        SetupCallout(
                            lead = stringResource(R.string.setup_callout_first_lead),
                            body = stringResource(R.string.setup_callout_first_body),
                            icon = Icons.Default.Info,
                            tint = MaterialTheme.colorScheme.primary,
                        )
                    }
                    stage == Stage.INTRO -> SetupCallout(
                        lead = stringResource(R.string.setup_callout_elsewhere_lead),
                        body = stringResource(R.string.setup_callout_elsewhere_body),
                        icon = Icons.Default.Info,
                        tint = MaterialTheme.colorScheme.primary,
                    )
                    stage == Stage.CODE || stage == Stage.PHOTO -> SetupCallout(
                        lead = stringResource(R.string.setup_callout_moves_lead),
                        body = stringResource(R.string.setup_callout_moves_body),
                    )
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
private fun ToggleRow(label: String, checked: Boolean, muted: Boolean = false, onChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
        Text(
            label,
            style = MaterialTheme.typography.bodyMedium,
            color = if (muted) Tone.secondary else MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f),
        )
        Switch(checked = checked, onCheckedChange = onChange)
    }
}

@Composable
private fun InlineMessage(message: String?) {
    if (message != null) Text(message, style = MaterialTheme.typography.bodySmall, color = Tone.red)
}

@Composable
private fun Caption(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = Tone.secondary, textAlign = TextAlign.Center)
}

@Composable
private fun OutcomeRow(icon: ImageVector, tint: Color, title: String, caption: String?) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.Top,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, color = tint)
            if (caption != null) Text(caption, style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
        }
        Box(Modifier.height(1.dp))
    }
}
