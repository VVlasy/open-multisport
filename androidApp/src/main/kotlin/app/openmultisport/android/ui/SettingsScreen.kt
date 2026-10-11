package app.openmultisport.android.ui

import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddAPhoto
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.DeleteForever
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.HelpOutline
import androidx.compose.material.icons.filled.HourglassEmpty
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.OpenInNew
import androidx.compose.material.icons.filled.PanTool
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PhonelinkErase
import androidx.compose.material.icons.filled.PrivacyTip
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.Watch
import androidx.compose.material.icons.filled.WatchOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.AvatarStore
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.CoreEnvironment
import app.openmultisport.android.LoginDeviceMode
import app.openmultisport.android.ProviderChoice
import app.openmultisport.android.R
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.sync.WatchKind
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.provider.demo.DemoBackend
import app.openmultisport.link.AppLanguage
import app.openmultisport.link.Localization
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.system.exitProcess
import androidx.compose.material.icons.filled.Sensors
import app.openmultisport.android.WatchChoice

/**
 * Everything that is not the card: preferences, the account's consents, the
 * photo, the watch, where the card is registered, and - behind ten taps - the
 * developer controls.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(viewModel: CardViewModel, onClose: (() -> Unit)? = null) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val status by viewModel.status.collectAsStateWithLifecycle()
    val isSignedIn by viewModel.isSignedIn.collectAsStateWithLifecycle()
    val avatarRevision by viewModel.avatarRevision.collectAsStateWithLifecycle()
    val link = viewModel.link
    val hasActivated by link.hasActivatedSession.collectAsStateWithLifecycle()
    val isPaired by link.isWatchPaired.collectAsStateWithLifecycle()
    val isInstalled by link.isWatchAppInstalled.collectAsStateWithLifecycle()
    val isReachable by link.isWatchReachable.collectAsStateWithLifecycle()
    val isTransferPending by link.isTransferPending.collectAsStateWithLifecycle()
    val isReclaimPending by link.isReclaimPending.collectAsStateWithLifecycle()
    val lastContact by link.lastWatchContactAt.collectAsStateWithLifecycle()
    val lastSynced by link.lastSyncedAt.collectAsStateWithLifecycle()
    val watchChoice by viewModel.watchChoice.collectAsStateWithLifecycle()
    val garminPendingAny by viewModel.garmin.isTransferPending.collectAsStateWithLifecycle()
    val garminLastContact by viewModel.garmin.lastContactAt.collectAsStateWithLifecycle()
    val garminReclaimPending by viewModel.garmin.isReclaimPending.collectAsStateWithLifecycle()
    val garminHolderAppMissing by viewModel.garmin.holderAppMissing.collectAsStateWithLifecycle()

    var developerMode by remember { mutableStateOf(CoreEnvironment.developerMode(context)) }
    var developerTaps by remember { mutableIntStateOf(0) }
    var fullBrightness by remember { mutableStateOf(CoreEnvironment.cardFullBrightness(context)) }
    var marketingConsent by remember { mutableStateOf(false) }
    var systemConsent by remember { mutableStateOf(false) }
    var consentsLoaded by remember { mutableStateOf(false) }
    var consentError by remember { mutableStateOf<String?>(null) }
    var deviceMatching by remember { mutableStateOf<String?>(null) }
    var smsViaEmail by remember { mutableStateOf<String?>(null) }
    var showWatchDetails by remember { mutableStateOf(false) }
    var showRegistrationDetails by remember { mutableStateOf(false) }
    var showPhotoChange by remember { mutableStateOf(false) }
    var showCardSetup by remember { mutableStateOf(false) }
    var showRevokeConfirm by remember { mutableStateOf(false) }
    var showForceRemoveConfirm by remember { mutableStateOf(false) }
    var showReclaimProgress by remember { mutableStateOf(false) }
    var showTransferProgress by remember { mutableStateOf(false) }
    var showFactoryResetConfirm by remember { mutableStateOf(false) }
    var showLanguagePicker by remember { mutableStateOf(false) }
    var showRegionPicker by remember { mutableStateOf(false) }
    var showProviderPicker by remember { mutableStateOf(false) }
    var showDeviceModePicker by remember { mutableStateOf(false) }
    var showPhotoOverridePicker by remember { mutableStateOf(false) }
    var photoOverride by remember { mutableStateOf(viewModel.photoStatusOverrideName) }
    // The demo backend is a plain object and cannot notify anyone; bumped by
    // every demo control to redraw the state lines above them.
    var demoRevision by remember { mutableIntStateOf(0) }

    val localAvatarPicker = rememberPhotoPicker(onPicked = viewModel::applyLocalAvatar, onError = {})
    val couldNotSave = stringResource(R.string.consent_could_not_save)
    val signInRequired = stringResource(R.string.diag_sign_in_required)
    val offline = stringResource(R.string.diag_offline)
    val needsConnection = stringResource(R.string.diag_needs_connection)

    LaunchedEffect(isSignedIn) {
        if (!isSignedIn) {
            deviceMatching = signInRequired
            smsViaEmail = signInRequired
            return@LaunchedEffect
        }
        if (!consentsLoaded) {
            viewModel.loadConsents()?.let {
                marketingConsent = it.marketing
                systemConsent = it.system
                consentsLoaded = true
            }
        }
        val unreachable = if (status is CardViewModel.Status.Offline) offline else needsConnection
        deviceMatching = viewModel.checkMatchingDevice()?.let {
            when {
                it.isMatching -> "Matching"
                it.hasActiveRegistrations -> "Active, not matching"
                else -> "No registrations"
            }
        } ?: unreachable
        smsViaEmail = viewModel.isSmsViaEmailAllowed()?.let { if (it) "Allowed" else "Not allowed" } ?: unreachable
    }

    /** Writes the consents, and puts the switch back if the server refused. */
    fun saveConsents(revertMarketing: Boolean?, revertSystem: Boolean?) {
        if (!consentsLoaded) return
        scope.launch {
            consentError = null
            val failure = viewModel.setConsents(marketingConsent, systemConsent)
            if (failure != null) {
                revertMarketing?.let { marketingConsent = it }
                revertSystem?.let { systemConsent = it }
                consentError = failure.ifEmpty { couldNotSave }
            }
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.tab_settings)) },
                navigationIcon = {
                    if (onClose != null) TextButton(onClick = onClose) { Text(stringResource(R.string.common_done)) }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            // ── General ──────────────────────────────────────────────
            SettingsSection(
                title = stringResource(R.string.settings_general),
                footer = if (facts.providerChoice == ProviderChoice.MULTISPORT) stringResource(R.string.settings_region_footer) else null,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                    Text(stringResource(R.string.settings_full_brightness), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                    Switch(checked = fullBrightness, onCheckedChange = { fullBrightness = it; CoreEnvironment.setCardFullBrightness(context, it) })
                }
                RowDivider()
                PickerRow(
                    label = stringResource(R.string.settings_language),
                    value = AppLanguage.named(Localization.preference(context))?.endonym ?: stringResource(R.string.settings_phone_language),
                ) { showLanguagePicker = true }
                if (facts.providerChoice == ProviderChoice.MULTISPORT) {
                    RowDivider()
                    PickerRow(
                        label = stringResource(R.string.region),
                        value = CoreEnvironment.currentRegion(context)?.displayName ?: "—",
                    ) { showRegionPicker = true }
                }
            }

            // Signed out, most of this page is dead controls - consents and
            // photos belong to an account, the watch belongs to a card.
            if (isSignedIn) {
                SettingsSection(
                    title = stringResource(R.string.notif_title),
                    footer = consentError ?: stringResource(R.string.consent_footer),
                    footerColor = if (consentError != null) Tone.red else Tone.secondary,
                ) {
                    ToggleSettingRow(stringResource(R.string.consent_marketing), marketingConsent) {
                        val previous = marketingConsent
                        marketingConsent = it
                        saveConsents(previous, null)
                    }
                    RowDivider()
                    ToggleSettingRow(stringResource(R.string.consent_system), systemConsent) {
                        val previous = systemConsent
                        systemConsent = it
                        saveConsents(null, previous)
                    }
                }

                // No card on this device, no face to change - the call carries
                // the installation id, and there isn't one. The developer tools
                // need no card, so the section still appears for them.
                if (!facts.needsCardSetup || developerMode) {
                    val hasStoredAvatar = remember(avatarRevision, facts.providerId, facts.accountId) {
                        AvatarStore.exists(context, facts.providerId, facts.accountId)
                    }
                    SettingsSection(
                        title = stringResource(R.string.settings_photo),
                        footer = if (!facts.needsCardSetup && facts.loginDeviceMode == LoginDeviceMode.COPY) stringResource(R.string.settings_photo_copy_footer) else null,
                    ) {
                        if (!facts.needsCardSetup) {
                            // Copy mode impersonates the registered device
                            // without disturbing it, and the wizard's
                            // SubmitPhotoChange is a disturbance. Here the
                            // photo changes locally and nothing is sent.
                            ActionRow(Icons.Default.AddAPhoto, stringResource(R.string.change_photo)) {
                                if (facts.loginDeviceMode == LoginDeviceMode.COPY) localAvatarPicker.chooseFromLibrary() else showPhotoChange = true
                            }
                        }
                        if (developerMode) {
                            if (!facts.needsCardSetup) RowDivider()
                            ActionRow(Icons.Default.Person, stringResource(R.string.settings_set_avatar_manually), developerOnly = true) {
                                localAvatarPicker.chooseFromLibrary()
                            }
                            if (hasStoredAvatar) {
                                RowDivider()
                                ActionRow(Icons.Default.DeleteForever, stringResource(R.string.settings_clear_avatar), tint = Tone.red, developerOnly = true) {
                                    viewModel.clearAvatar()
                                }
                            }
                            // As a fresh install would have it: no flag about a
                            // Garmin, no watch chosen. The watch is not told.
                            RowDivider()
                            ActionRow(Icons.Default.WatchOff, stringResource(R.string.settings_reset_garmin), tint = Tone.orange, developerOnly = true) {
                                viewModel.resetGarminConnection()
                            }
                        }
                    }
                }

                // ── Watch ────────────────────────────────────────────
                val block = transferBlock(viewModel)
                // The watch this section is about: the one holding the card, else
                // the one the member last handed it to or chose. Not a setting -
                // what was selected at the transfer is what shows here.
                val sectionKind = if (facts.cardLocation == CardLocation.WATCH && facts.holderWatchKind != null) {
                    if (facts.holderWatchKind == WatchKind.GARMIN) WatchChoice.Kind.GARMIN else WatchChoice.Kind.WEAR
                } else {
                    watchChoice
                }
                val watchBlock = block ?: kindBlock(viewModel, sectionKind)
                val watchStatus = watchStatus(facts, watchBlock, isTransferPending, isReclaimPending || garminReclaimPending, hasActivated, isPaired, isInstalled, lastContact, garminPendingAny, garminLastContact, sectionKind)
                val watchSectionTitle = when (sectionKind) {
                    WatchChoice.Kind.GARMIN -> stringResource(R.string.watch_kind_garmin)
                    WatchChoice.Kind.WEAR -> stringResource(R.string.watch_kind_wear)
                    null -> stringResource(R.string.settings_watch)
                }
                SettingsSection(title = watchSectionTitle, footer = watchStatus.explanation) {
                    Spacer(Modifier.size(4.dp))
                    SectionStatusPanel(
                        tint = watchStatus.tint,
                        title = watchStatus.title,
                        caption = watchStatus.caption,
                        captionIcon = if (watchStatus.caption != null) Icons.Default.Sync else null,
                        busy = watchStatus.busy,
                    ) { Icon(watchStatus.icon, contentDescription = null, tint = watchStatus.tint, modifier = Modifier.size(28.dp)) }
                    Spacer(Modifier.size(4.dp))

                    when (facts.cardLocation) {
                        CardLocation.PHONE -> ActionRow(
                            Icons.Default.Watch,
                            stringResource(R.string.settings_transfer_to_watch),
                            // Also disabled while a hand-off is in flight either way.
                            enabled = !isTransferPending && !isReclaimPending && !garminPendingAny && !garminReclaimPending && !facts.isAwaitingInstallationReturn,
                        ) { showTransferProgress = true }
                        CardLocation.WATCH -> {
                            ActionRow(Icons.Default.Smartphone, stringResource(R.string.settings_return_to_phone)) { showReclaimProgress = true }
                            if (facts.canRevokeFromWatch) {
                                RowDivider()
                                ActionRow(Icons.Default.Cancel, stringResource(R.string.settings_revoke_48h), tint = Tone.red) { showRevokeConfirm = true }
                            } else if (!viewModel.isHolderReachable()) {
                                // The watch is not here to answer, so the id
                                // cannot come back through it: the way out is
                                // by force, and the dialog says what it costs.
                                RowDivider()
                                ActionRow(Icons.Default.Cancel, stringResource(R.string.settings_force_remove), tint = Tone.red) { showForceRemoveConfirm = true }
                            }
                        }
                        // Deliberately not the reclaim: the watch has already
                        // been sent the revoke, so there is nothing to wait for.
                        CardLocation.REVOKED -> ActionRow(Icons.Default.Smartphone, stringResource(R.string.settings_use_here_again)) { viewModel.useCardHereAgain() }
                    }
                    RowDivider()
                    DisclosureRow(stringResource(R.string.settings_connection_details), showWatchDetails) { showWatchDetails = !showWatchDetails }
                    // The chosen kind's details; the other kind's are not this section's.
                    if (showWatchDetails && sectionKind == WatchChoice.Kind.GARMIN) {
                        val garminReady by viewModel.garmin.isReady.collectAsStateWithLifecycle()
                        val garminAvailable by viewModel.garmin.isConnectMobileAvailable.collectAsStateWithLifecycle()
                        val garminDevices by viewModel.garmin.devices.collectAsStateWithLifecycle()
                        LabeledValue(stringResource(R.string.garmin_section)) {
                            when {
                                !garminReady -> StatusPill(stringResource(R.string.watch_checking), Tone.secondary)
                                !garminAvailable -> StatusPill(stringResource(R.string.garmin_connect_missing), Tone.secondary, Icons.Default.WatchOff)
                                garminDevices.isEmpty() -> StatusPill(stringResource(R.string.garmin_no_devices), Tone.secondary, Icons.Default.WatchOff)
                                else -> StatusPill(garminDevices.size.toString(), Tone.green, Icons.Default.Watch)
                            }
                        }
                        for (device in garminDevices) {
                            LabeledValue(device.name) {
                                if (device.appInstalled) StatusPill(stringResource(R.string.garmin_app_installed), Tone.green, Icons.Default.Watch)
                                else StatusPill(stringResource(R.string.garmin_app_missing), Tone.orange, Icons.Default.WatchOff)
                            }
                        }
                        LabeledValue(stringResource(R.string.watch_last_contact)) {
                            Text(garminLastContact?.let { formatRelative(it) } ?: stringResource(R.string.common_not_yet), color = Tone.secondary)
                        }
                        if (garminAvailable) {
                            ActionRow(Icons.Default.Sync, stringResource(R.string.garmin_refresh)) { viewModel.garmin.refreshDevices() }
                        }
                        Text(stringResource(R.string.garmin_details_note), style = MaterialTheme.typography.bodySmall, color = Tone.secondary, modifier = Modifier.padding(vertical = 6.dp))
                    } else if (showWatchDetails) {
                        LabeledValue(stringResource(R.string.watch_app)) {
                            when {
                                !hasActivated -> StatusPill(stringResource(R.string.watch_checking), Tone.secondary)
                                !isPaired -> StatusPill(stringResource(R.string.watch_no_watch_paired), Tone.secondary, Icons.Default.WatchOff)
                                isInstalled -> StatusPill(stringResource(R.string.watch_installed), Tone.green, Icons.Default.Watch)
                                else -> StatusPill(stringResource(R.string.watch_not_installed), Tone.orange, Icons.Default.WatchOff)
                            }
                        }
                        // No colour: "No" is the normal, healthy reading for a watch on a wrist.
                        LabeledValue(stringResource(R.string.watch_connected_now)) {
                            Text(stringResource(if (isReachable) R.string.common_yes else R.string.common_no), color = Tone.secondary)
                        }
                        LabeledValue(stringResource(R.string.watch_last_contact)) {
                            Text(lastContact?.let { formatRelative(it) } ?: stringResource(R.string.common_not_yet), color = Tone.secondary)
                        }
                        LabeledValue(stringResource(R.string.watch_card_sent)) {
                            Text(lastSynced?.let { formatDateTime(it) } ?: stringResource(R.string.common_not_yet), color = Tone.secondary)
                        }
                        Text(stringResource(R.string.watch_details_note), style = MaterialTheme.typography.bodySmall, color = Tone.secondary, modifier = Modifier.padding(vertical = 6.dp))
                    }
                }
            }

            // ── Device registration ──────────────────────────────────
            val registration = registrationStatus(facts, isSignedIn)
            SettingsSection(title = stringResource(R.string.settings_device_registration), footer = registration.explanation) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                    Icon(registration.icon, contentDescription = null, tint = registration.tint, modifier = Modifier.size(24.dp))
                    Text(registration.title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                }
                if (isSignedIn && (facts.needsCardSetup || facts.isRegisteredElsewhere)) {
                    RowDivider()
                    ActionRow(Icons.Default.PhonelinkErase, stringResource(R.string.settings_set_up_here)) { showCardSetup = true }
                }
                RowDivider()
                // The verdict, not the puzzle. Ten taps on it is the only way
                // into the developer section.
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            if (developerMode) return@clickable
                            developerTaps += 1
                            if (developerTaps >= 10) {
                                developerTaps = 0
                                developerMode = true
                                CoreEnvironment.setDeveloperMode(context, true)
                            }
                        }
                        .padding(vertical = 8.dp),
                ) {
                    Text(stringResource(R.string.settings_registration), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                    val registered = facts.registeredInstallationId
                    when {
                        registered == null -> StatusPill(stringResource(R.string.registration_nowhere), Tone.secondary, Icons.Default.HelpOutline)
                        facts.isRegisteredToThisInstall && facts.isInstallationOnWatch -> StatusPill(stringResource(R.string.registration_this_install_on_watch), Tone.green, Icons.Default.Watch)
                        facts.isRegisteredToThisInstall -> StatusPill(stringResource(R.string.registration_this_install), Tone.green, Icons.Default.CheckCircle)
                        else -> StatusPill(stringResource(R.string.registration_another_install), Tone.red, Icons.Default.PhonelinkErase)
                    }
                }
                // The one part of the registration a member can check against
                // their own knowledge.
                facts.setupPhoneNumber?.takeIf { it.isNotEmpty() }?.let { phone ->
                    RowDivider()
                    LabeledValue(stringResource(R.string.settings_set_up_with)) { Text(phone, color = Tone.secondary) }
                }
                if (developerMode) {
                    RowDivider()
                    // The id while the phone holds it; the fingerprint - all
                    // the phone keeps - while the watch does.
                    IdentityRow(
                        stringResource(if (facts.isInstallationOnWatch) R.string.registration_this_install_fingerprint else R.string.registration_this_install),
                        facts.installationId.ifEmpty { facts.installationFingerprint },
                        developerOnly = true,
                    )
                    IdentityRow(
                        stringResource(R.string.settings_card_registered_to),
                        facts.registeredInstallationId ?: stringResource(R.string.settings_not_registered_anywhere),
                        monospaced = facts.registeredInstallationId != null,
                        developerOnly = true,
                    )
                }
                RowDivider()
                DisclosureRow(stringResource(R.string.settings_diagnostics), showRegistrationDetails) { showRegistrationDetails = !showRegistrationDetails }
                if (showRegistrationDetails) {
                    LabeledValue(stringResource(R.string.diag_device_matching)) {
                        Text(
                            deviceMatching?.let { diagnosticLabel(it) } ?: "…",
                            color = if (deviceMatching == "Matching") Tone.green else Tone.secondary,
                        )
                    }
                    LabeledValue(stringResource(R.string.diag_sms_via_email)) {
                        Text(smsViaEmail?.let { diagnosticLabel(it) } ?: "…", color = Tone.secondary)
                    }
                }
            }

            // ── Developer ────────────────────────────────────────────
            if (developerMode) {
                SettingsSection(
                    title = stringResource(R.string.settings_developer),
                    footer = stringResource(R.string.settings_photo_override_footer),
                ) {
                    PickerRow(stringResource(R.string.settings_backend), facts.providerChoice.displayName) { showProviderPicker = true }
                    RowDivider()
                    PickerRow(stringResource(R.string.settings_login_device_id), deviceModeLabel(facts.loginDeviceMode)) { showDeviceModePicker = true }
                    RowDivider()
                    PickerRow(stringResource(R.string.settings_photo_override), photoOverrideLabel(photoOverride)) { showPhotoOverridePicker = true }
                    RowDivider()
                    ActionRow(Icons.Default.RestartAlt, stringResource(R.string.settings_run_setup_again), tint = Tone.orange) { showCardSetup = true }
                    RowDivider()
                    ActionRow(null, stringResource(R.string.settings_hide_developer)) {
                        developerMode = false
                        CoreEnvironment.setDeveloperMode(context, false)
                    }
                    RowDivider()
                    ActionRow(Icons.Default.DeleteForever, stringResource(R.string.settings_factory_reset), tint = Tone.red) { showFactoryResetConfirm = true }
                }

                // Plays the server, so every state the real one can put the
                // app in is reachable without touching a real account.
                if (facts.providerChoice == ProviderChoice.DEMO) {
                    val cardLine = remember(demoRevision, facts.installationId) { DemoBackend.describe(facts.installationId) }
                    val photoStatus = remember(demoRevision) { DemoBackend.photoStatus }
                    val refusing = remember(demoRevision) { DemoBackend.refusePhotoChange }
                    fun runDemo(change: () -> Unit) {
                        viewModel.runDemo(change)
                        demoRevision += 1
                    }
                    SettingsSection(
                        title = stringResource(R.string.settings_demo_backend),
                        footer = stringResource(R.string.settings_demo_footer, DemoBackend.SMS_CODE.toString()),
                    ) {
                        LabeledValue(stringResource(R.string.tab_card)) { Text(cardLine, color = Tone.secondary, style = MaterialTheme.typography.bodySmall) }
                        LabeledValue(stringResource(R.string.settings_photo)) { Text(demoPhotoLabel(photoStatus), color = Tone.secondary) }
                        RowDivider()
                        ActionRow(Icons.Default.PhonelinkErase, stringResource(R.string.demo_register_elsewhere)) { runDemo { DemoBackend.moveCardToAnotherDevice() } }
                        RowDivider()
                        ActionRow(Icons.Default.CreditCard, stringResource(R.string.demo_remove_all)) { runDemo { DemoBackend.clearVirtualAccess() } }
                        RowDivider()
                        ActionRow(Icons.Default.PanTool, stringResource(R.string.demo_refuse_next_visit)) { runDemo { DemoBackend.refuseNextVisit() } }
                        RowDivider()
                        ActionRow(Icons.Default.Verified, stringResource(R.string.demo_approve_photo)) { runDemo { DemoBackend.approvePhoto() } }
                        RowDivider()
                        ActionRow(Icons.Default.HourglassEmpty, stringResource(R.string.demo_hold_photo)) { runDemo { DemoBackend.holdPhotoForReview() } }
                        RowDivider()
                        ActionRow(Icons.Default.Cancel, stringResource(R.string.demo_reject_photo)) { runDemo { DemoBackend.rejectPhoto() } }
                        RowDivider()
                        ActionRow(Icons.Default.Block, stringResource(if (refusing) R.string.demo_accept_photo_changes else R.string.demo_refuse_photo_change)) {
                            runDemo { DemoBackend.refusePhotoChange = !DemoBackend.refusePhotoChange }
                        }
                        RowDivider()
                        ActionRow(Icons.Default.RestartAlt, stringResource(R.string.demo_reset), tint = Tone.red) { runDemo { DemoBackend.reset() } }
                    }
                }
            }

            // ── About ────────────────────────────────────────────────
            CoreEnvironment.currentRegion(context)?.let { region ->
                val links = listOfNotNull(
                    region.aboutUrl.takeIf { it.isNotEmpty() }?.let { Triple(Icons.Default.Info, R.string.about_multisport, it) },
                    region.faqUrl.takeIf { it.isNotEmpty() }?.let { Triple(Icons.Default.HelpOutline, R.string.about_faq, it) },
                    region.termsUrl.takeIf { it.isNotEmpty() }?.let { Triple(Icons.Default.Description, R.string.about_terms, it) },
                    region.privacyUrl.takeIf { it.isNotEmpty() }?.let { Triple(Icons.Default.PrivacyTip, R.string.about_privacy, it) },
                )
                if (links.isNotEmpty()) {
                    SettingsSection(title = stringResource(R.string.about_multisport)) {
                        links.forEachIndexed { index, (icon, label, url) ->
                            if (index > 0) RowDivider()
                            ActionRow(icon, stringResource(label), trailing = Icons.Default.OpenInNew) {
                                context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri()))
                            }
                        }
                    }
                }
            }

            if (isSignedIn) {
                SettingsSection(footer = if (facts.cardLocation == CardLocation.WATCH) stringResource(R.string.settings_sign_out_footer) else null) {
                    ActionRow(null, stringResource(R.string.sign_out), tint = Tone.red) { viewModel.signOut(); onClose?.invoke() }
                }
            }
            Spacer(Modifier.size(8.dp))
        }
    }

    // ── Sheets and dialogs ───────────────────────────────────────────
    if (showLanguagePicker) {
        val options = listOf<Pair<String?, String>>(null to stringResource(R.string.settings_phone_language)) + AppLanguage.all.map { it.code to it.endonym }
        ChoiceDialog(
            title = stringResource(R.string.settings_language),
            options = options,
            selected = Localization.preference(context),
            onDismiss = { showLanguagePicker = false },
        ) { code ->
            showLanguagePicker = false
            // The strings bundle has to be swapped before the screen is
            // rebuilt, so the rebuilt views resolve their text against the new language.
            Localization.setPreference(context, code)
            context.findActivity()?.recreate()
        }
    }
    if (showRegionPicker) {
        ChoiceDialog(
            title = stringResource(R.string.region),
            options = CoreEnvironment.regions.map { it.code to "${flagEmoji(it.code)}  ${it.displayName}" },
            selected = CoreEnvironment.region(context),
            onDismiss = { showRegionPicker = false },
        ) { code ->
            showRegionPicker = false
            if (code != null && code != CoreEnvironment.region(context)) viewModel.changeRegion(code)
        }
    }
    if (showProviderPicker) {
        ChoiceDialog(
            title = stringResource(R.string.settings_backend),
            options = ProviderChoice.entries.map { it.name to it.displayName },
            selected = facts.providerChoice.name,
            onDismiss = { showProviderPicker = false },
        ) { name ->
            showProviderPicker = false
            ProviderChoice.entries.firstOrNull { it.name == name }?.let { viewModel.setProvider(it) }
        }
    }
    if (showDeviceModePicker) {
        ChoiceDialog(
            title = stringResource(R.string.settings_login_device_id),
            options = LoginDeviceMode.entries.map { it.name to deviceModeLabel(it) },
            selected = facts.loginDeviceMode.name,
            onDismiss = { showDeviceModePicker = false },
        ) { name ->
            showDeviceModePicker = false
            LoginDeviceMode.entries.firstOrNull { it.name == name }?.let { viewModel.setLoginDeviceMode(it) }
        }
    }
    if (showPhotoOverridePicker) {
        // Forces the photo status through the core, so the card's notice and
        // the watch's warning see the same thing. Empty means the server's
        // answer stands.
        ChoiceDialog(
            title = stringResource(R.string.settings_photo_override),
            options = PHOTO_OVERRIDE_CHOICES.map { it to photoOverrideLabel(it.ifEmpty { null }) },
            selected = photoOverride ?: "",
            onDismiss = { showPhotoOverridePicker = false },
        ) { name ->
            showPhotoOverridePicker = false
            val chosen = name?.takeIf { it.isNotEmpty() }
            photoOverride = chosen
            viewModel.setPhotoStatusOverride(chosen)
        }
    }
    if (showPhotoChange) PhotoChangeDialog(viewModel) { showPhotoChange = false }
    if (showCardSetup) CardSetupDialog(viewModel) { showCardSetup = false }
    if (showReclaimProgress) {
        CustodyProgressSheet(
            Handoff.TO_PHONE, blocked = null, isPending = isReclaimPending || garminReclaimPending,
            onConfirm = viewModel::reclaimToPhone, onCancelReturn = viewModel::cancelReclaim, onForceRemove = viewModel::forceRemoveFromWatch,
            holderAppGone = holderAppGone(garminReclaimPending, garminHolderAppMissing, isReclaimPending, isPaired, isInstalled),
            onRestoreFromServer = viewModel::restoreFromServer,
        ) { showReclaimProgress = false }
    }
    if (showTransferProgress) {
        val garminPending by viewModel.garmin.isTransferPending.collectAsStateWithLifecycle()
        CustodyProgressSheet(
            Handoff.TO_WATCH,
            blocked = transferBlock(viewModel),
            isPending = isTransferPending || garminPending,
            viewModel = viewModel,
            onConfirm = { target -> viewModel.transferToWatch(target ?: CardViewModel.TransferTarget.Wear) },
            onCancel = { target -> viewModel.cancelTransfer(target) },
        ) { showTransferProgress = false }
    }
    if (showForceRemoveConfirm) {
        AlertDialog(
            onDismissRequest = { showForceRemoveConfirm = false },
            title = { Text(stringResource(R.string.force_remove_title)) },
            text = { Text(stringResource(R.string.force_remove_detail)) },
            confirmButton = {
                TextButton(onClick = { showForceRemoveConfirm = false; viewModel.forceRemoveFromWatch() }) {
                    Text(stringResource(R.string.force_remove_action), color = Tone.red)
                }
            },
            dismissButton = { TextButton(onClick = { showForceRemoveConfirm = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
    if (showRevokeConfirm) {
        AlertDialog(
            onDismissRequest = { showRevokeConfirm = false },
            title = { Text(stringResource(R.string.revoke_title)) },
            text = { Text(stringResource(R.string.revoke_detail)) },
            confirmButton = {
                TextButton(onClick = { showRevokeConfirm = false; viewModel.revokeFromWatch() }) {
                    Text(stringResource(R.string.revoke_action), color = Tone.red)
                }
            },
            dismissButton = { TextButton(onClick = { showRevokeConfirm = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
    if (showFactoryResetConfirm) {
        AlertDialog(
            onDismissRequest = { showFactoryResetConfirm = false },
            title = { Text(stringResource(R.string.settings_factory_reset)) },
            text = { Text(stringResource(R.string.factory_reset_detail)) },
            confirmButton = {
                TextButton(onClick = {
                    showFactoryResetConfirm = false
                    // The watch first, while there is still a session to say it
                    // over: the sign-out is a data item, so it survives the exit
                    // below and lands when the watch next connects.
                    link.sendSignOut()
                    scope.launch {
                        delay(800)
                        CoreEnvironment.resetToFactory(context)
                        exitProcess(0)
                    }
                }) { Text(stringResource(R.string.factory_reset_action), color = Tone.red) }
            },
            dismissButton = { TextButton(onClick = { showFactoryResetConfirm = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
}

// ── Section models ─────────────────────────────────────────────────────

private data class WatchStatus(
    val icon: ImageVector,
    val tint: Color,
    val title: String,
    val caption: String? = null,
    val busy: Boolean = false,
    val explanation: String,
)

/**
 * The one fact the watch section leads with: where the card is, and whether
 * anything needs doing about it. The order is the design: both in-flight
 * hand-offs come before custody because custody lies during both, and the
 * supersede comes before everything.
 */
@Composable
private fun watchStatus(
    facts: CardViewModel.Facts,
    block: TransferBlock?,
    isTransferPending: Boolean,
    isReclaimPending: Boolean,
    hasActivated: Boolean,
    isPaired: Boolean,
    isInstalled: Boolean,
    lastContact: Long?,
    garminPending: Boolean = false,
    garminContact: Long? = null,
    choice: WatchChoice.Kind? = null,
): WatchStatus {
    // The Garmin's contact counts when the Garmin is the watch.
    val garminIsTheWatch = choice == WatchChoice.Kind.GARMIN
    val contactCaption = (if (garminIsTheWatch) garminContact else lastContact)?.let { stringResource(R.string.watch_checked_in, formatRelative(it)) }
    if (facts.cardLocation == CardLocation.WATCH && facts.isDeviceSuperseded) {
        return WatchStatus(Icons.Default.Warning, Tone.red, stringResource(R.string.watch_status_moved_title), explanation = stringResource(R.string.watch_status_moved_detail))
    }
    if (isTransferPending || garminPending) {
        return WatchStatus(
            Icons.Default.Watch, MaterialTheme.colorScheme.primary,
            stringResource(if (garminPending) R.string.watch_status_handing_garmin_title else R.string.watch_status_handing_title),
            caption = stringResource(R.string.watch_status_handing_caption),
            busy = true,
            explanation = stringResource(R.string.watch_status_handing_detail),
        )
    }
    if (isReclaimPending || facts.isAwaitingInstallationReturn) {
        // Custody is home; the id is still on its way. One state for both
        // halves of the wait, since the member cannot act on the difference.
        return WatchStatus(
            Icons.Default.Smartphone, MaterialTheme.colorScheme.primary,
            stringResource(R.string.watch_status_awaiting_return_title),
            busy = true,
            explanation = stringResource(R.string.watch_status_awaiting_return_detail),
        )
    }
    return when (facts.cardLocation) {
        CardLocation.PHONE -> if (block != null) {
            WatchStatus(block.icon, block.tint, block.title, explanation = block.detail)
        } else {
            WatchStatus(Icons.Default.Watch, MaterialTheme.colorScheme.primary, stringResource(R.string.watch_status_on_phone_title), explanation = stringResource(R.string.watch_status_on_phone_detail))
        }
        CardLocation.WATCH -> if (facts.holderWatchKind == WatchKind.GARMIN) {
            WatchStatus(Icons.Default.Watch, MaterialTheme.colorScheme.primary, stringResource(R.string.watch_status_on_garmin_title), caption = contactCaption, explanation = stringResource(R.string.watch_status_on_garmin_detail))
        } else if (hasActivated && isPaired && !isInstalled) {
            WatchStatus(Icons.Default.WatchOff, Tone.orange, stringResource(R.string.watch_status_on_watch_title), caption = contactCaption, explanation = stringResource(R.string.watch_status_app_missing_detail))
        } else {
            WatchStatus(Icons.Default.Watch, MaterialTheme.colorScheme.primary, stringResource(R.string.watch_status_on_watch_title), caption = contactCaption, explanation = stringResource(R.string.watch_status_on_watch_detail))
        }
        CardLocation.REVOKED -> WatchStatus(Icons.Default.Cancel, Tone.red, stringResource(R.string.watch_status_revoked_title), explanation = stringResource(R.string.watch_status_revoked_detail))
    }
}

private data class RegistrationStatus(val icon: ImageVector, val tint: Color, val title: String, val explanation: String? = null)

@Composable
private fun registrationStatus(facts: CardViewModel.Facts, isSignedIn: Boolean): RegistrationStatus = when {
    !isSignedIn -> RegistrationStatus(Icons.Default.HelpOutline, Tone.secondary, stringResource(R.string.registration_signed_out))
    facts.isRegisteredElsewhere -> RegistrationStatus(Icons.Default.PhonelinkErase, Tone.red, stringResource(R.string.registration_elsewhere_title), stringResource(R.string.registration_elsewhere_detail))
    facts.needsCardSetup -> RegistrationStatus(Icons.Default.Warning, Tone.orange, stringResource(R.string.registration_not_set_up_title), stringResource(R.string.registration_not_set_up_detail))
    facts.bindingInstallationId != null -> RegistrationStatus(Icons.Default.CheckCircle, Tone.green, stringResource(R.string.registration_held_here))
    else -> RegistrationStatus(Icons.Default.Smartphone, Tone.secondary, stringResource(R.string.registration_not_claimed))
}

/** Stored raw and localized here, so the green test compares English against English in every language. */
@Composable
private fun diagnosticLabel(raw: String): String = when (raw) {
    "Matching" -> stringResource(R.string.diag_matching)
    "Active, not matching" -> stringResource(R.string.diag_active_not_matching)
    "No registrations" -> stringResource(R.string.diag_no_registrations)
    "Allowed" -> stringResource(R.string.diag_allowed)
    "Not allowed" -> stringResource(R.string.diag_not_allowed)
    else -> raw
}

@Composable
private fun deviceModeLabel(mode: LoginDeviceMode): String = when (mode) {
    LoginDeviceMode.GENERATE -> stringResource(R.string.device_mode_generate)
    LoginDeviceMode.COPY -> stringResource(R.string.device_mode_copy)
}

/** Enum names the override picker offers; the empty key is the server's own answer. */
private val PHOTO_OVERRIDE_CHOICES = listOf("", "VERIFIED", "UNVERIFIED", "REVERIFICATION", "REJECTED")

@Composable
private fun photoOverrideLabel(name: String?): String = when (name) {
    null -> stringResource(R.string.photo_override_server)
    else -> demoPhotoLabel(PhotoVerificationStatus.entries.firstOrNull { it.name == name } ?: PhotoVerificationStatus.UNKNOWN)
}

@Composable
private fun demoPhotoLabel(status: PhotoVerificationStatus): String = when (status) {
    PhotoVerificationStatus.VERIFIED -> stringResource(R.string.demo_photo_approved)
    PhotoVerificationStatus.UNVERIFIED -> stringResource(R.string.demo_photo_in_review)
    PhotoVerificationStatus.REJECTED -> stringResource(R.string.demo_photo_rejected)
    PhotoVerificationStatus.REVERIFICATION -> stringResource(R.string.demo_photo_reverification)
    PhotoVerificationStatus.UNKNOWN -> stringResource(R.string.status_unknown)
}

// ── Rows ───────────────────────────────────────────────────────────────

@Composable
private fun ActionRow(
    icon: ImageVector?,
    label: String,
    tint: Color = MaterialTheme.colorScheme.primary,
    enabled: Boolean = true,
    developerOnly: Boolean = false,
    trailing: ImageVector? = null,
    onClick: () -> Unit,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .padding(vertical = 12.dp),
    ) {
        val color = if (enabled) tint else Tone.secondary
        if (icon != null) Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(20.dp))
        Text(label, style = MaterialTheme.typography.bodyMedium, color = color, modifier = Modifier.weight(1f))
        if (developerOnly) DeveloperBadge()
        if (trailing != null) Icon(trailing, contentDescription = null, tint = Tone.secondary, modifier = Modifier.size(14.dp))
    }
}

@Composable
private fun ToggleSettingRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
        Text(label, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange)
    }
}

@Composable
private fun PickerRow(label: String, value: String, onClick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 12.dp),
    ) {
        Text(label, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.bodyMedium, color = Tone.secondary)
        Spacer(Modifier.width(4.dp))
        Icon(Icons.Default.ArrowDropDown, contentDescription = null, tint = Tone.secondary)
    }
}

@Composable
private fun DisclosureRow(label: String, expanded: Boolean, onClick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 12.dp),
    ) {
        Text(label, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
        Icon(
            Icons.Default.ArrowDropDown,
            contentDescription = null,
            tint = Tone.secondary,
            modifier = Modifier.size(20.dp).then(if (expanded) Modifier else Modifier),
        )
    }
}

/** A single-choice list in a dialog: the settings picker shape. */
@Composable
private fun ChoiceDialog(
    title: String,
    options: List<Pair<String?, String>>,
    selected: String?,
    onDismiss: () -> Unit,
    onSelect: (String?) -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column {
                options.forEach { (value, label) ->
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                            .selectable(selected = value == selected, onClick = { onSelect(value) })
                            .padding(vertical = 6.dp),
                    ) {
                        RadioButton(selected = value == selected, onClick = { onSelect(value) })
                        Text(label, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_cancel)) } },
    )
}
