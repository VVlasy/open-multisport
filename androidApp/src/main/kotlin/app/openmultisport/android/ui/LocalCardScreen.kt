package app.openmultisport.android.ui

import androidx.compose.material.icons.filled.Settings
import android.view.WindowManager
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.CoreEnvironment
import app.openmultisport.android.R
import app.openmultisport.core.cards.LocalCard
import app.openmultisport.core.cards.LocalCardException
import app.openmultisport.core.cards.LocalCardProblem
import app.openmultisport.core.cards.LocalCards
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.render.BarcodeReader

/**
 * One of the person's own cards: the code, as big as the screen allows, and
 * the name over it. Nothing moves - a fixed code has no countdown, no
 * photo, no custody - so this is the simplest screen in the app.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LocalCardScreen(viewModel: CardViewModel, card: LocalCard, onBack: () -> Unit) {
    val context = LocalContext.current
    var showEditor by rememberSaveable { mutableStateOf(false) }
    var showCardSettings by rememberSaveable { mutableStateOf(false) }
    var showDeleteConfirm by rememberSaveable { mutableStateOf(false) }

    // Same rule as the membership card: a dim screen is the most common
    // reason a reader will not scan, and it is the person's screen.
    val fullBrightness = CoreEnvironment.cardFullBrightness(context)
    DisposableEffect(fullBrightness) {
        val window = context.findActivity()?.window
        val token = if (fullBrightness && window != null) ScreenBrightness.raise(window) else null
        onDispose {
            if (token != null && window != null) ScreenBrightness.restore(window, raisedBy = token)
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(card.name) },
                navigationIcon = {
                    IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.tab_card)) }
                },
                actions = {
                    // This card's own page of Settings - edit, remove.
                    IconButton(onClick = { showCardSettings = true }) {
                        Icon(Icons.Default.Settings, contentDescription = stringResource(R.string.card_settings))
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // The card itself, where the wallet's card flies to.
            val tile = rememberWalletTiles(viewModel).firstOrNull { it.key == card.id }
            if (tile != null) {
                PageCard(tile)
            } else {
                Surface(
                    shape = RoundedCornerShape(20.dp),
                    color = card.tileColour,
                    contentColor = Color.White,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(card.name, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                        if (card.note.isNotBlank()) {
                            Text(card.note, style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.85f))
                        }
                    }
                }
            }
            Spacer(Modifier.height(4.dp))
            CheckInCode(card.render(), maxHeight = 300.dp, modifier = Modifier.fillMaxWidth())
            Text(
                card.payload,
                fontFamily = FontFamily.Monospace,
                style = MaterialTheme.typography.bodyMedium,
                color = Tone.secondary,
                textAlign = TextAlign.Center,
            )
            Text(
                "${symbologyLabel(card.symbology)} · ${stringResource(R.string.local_card_fixed_code)}",
                style = MaterialTheme.typography.bodySmall,
                color = Tone.secondary,
                textAlign = TextAlign.Center,
            )
            Text(
                stringResource(R.string.local_card_not_on_watch),
                style = MaterialTheme.typography.bodySmall,
                color = Tone.secondary,
                textAlign = TextAlign.Center,
            )
        }
    }

    if (showCardSettings) {
        Dialog(onDismissRequest = { showCardSettings = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            SettingsScreen(viewModel, onClose = { showCardSettings = false }, card = card.id)
        }
    }
    if (showEditor) {
        LocalCardEditor(viewModel, initial = card, onClose = { showEditor = false })
    }
    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            title = { Text(stringResource(R.string.local_card_delete)) },
            text = { Text(stringResource(R.string.local_card_delete_confirm, card.name)) },
            confirmButton = {
                TextButton(onClick = {
                    showDeleteConfirm = false
                    viewModel.deleteLocalCard(card.id)
                    onBack()
                }) { Text(stringResource(R.string.local_card_delete), color = Tone.red) }
            },
            dismissButton = { TextButton(onClick = { showDeleteConfirm = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
}

/**
 * The form behind "add a card" and "edit": a name, the code and how to draw
 * it, a note and a colour. The code can be read off a photo - of the card
 * or of a screenshot - which fills in both the text and the symbology.
 *
 * @param initial the card being edited, or null for a new one.
 * @param scanFirst whether to open the photo picker straight away, for the
 *   "scan" way in.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LocalCardEditor(
    viewModel: CardViewModel,
    initial: LocalCard?,
    scanFirst: Boolean = false,
    onClose: () -> Unit,
    onSaved: ((LocalCard) -> Unit)? = null,
) {
    var name by rememberSaveable { mutableStateOf(initial?.name ?: "") }
    var payload by rememberSaveable { mutableStateOf(initial?.payload ?: "") }
    var symbologyName by rememberSaveable { mutableStateOf((initial?.symbology ?: Symbology.QR).name) }
    var note by rememberSaveable { mutableStateOf(initial?.note ?: "") }
    var colour by rememberSaveable { mutableStateOf(initial?.colorHex ?: LocalCards.COLOURS.first()) }
    var problem by remember { mutableStateOf<LocalCardProblem?>(null) }
    var scanMessage by remember { mutableStateOf<String?>(null) }
    var scanned by remember { mutableStateOf(false) }
    val symbology = Symbology.entries.firstOrNull { it.name == symbologyName } ?: Symbology.QR

    val noCodeFound = stringResource(R.string.card_editor_scan_none)
    val codeFound = stringResource(R.string.card_editor_scan_found)
    val picker = rememberPhotoPicker(
        onPicked = { bitmap ->
            val found = BarcodeReader.read(bitmap)
            if (found == null) {
                scanMessage = noCodeFound
                scanned = false
            } else {
                payload = found.payload
                symbologyName = found.symbology.name
                scanMessage = codeFound
                scanned = true
                problem = null
            }
        },
        onError = { scanMessage = it },
    )
    // The "scan" way in opens the picker before the form has been seen: the
    // photo is the point, and the fields fill in from it.
    var openedPicker by rememberSaveable { mutableStateOf(false) }
    androidx.compose.runtime.LaunchedEffect(scanFirst) {
        if (scanFirst && !openedPicker) {
            openedPicker = true
            if (picker.cameraAvailable) picker.takePhoto() else picker.chooseFromLibrary()
        }
    }

    fun save() {
        val result = LocalCards.prepare(
            name = name,
            payload = payload,
            symbology = symbology,
            note = note,
            colorHex = colour,
            id = initial?.id,
            nowMillis = initial?.createdAtMillis ?: System.currentTimeMillis(),
        )
        result.fold(
            onSuccess = { card ->
                viewModel.saveLocalCard(card)
                onClose()
                onSaved?.invoke(card)
            },
            onFailure = { failure -> problem = (failure as? LocalCardException)?.problem ?: LocalCardProblem.PAYLOAD_EMPTY },
        )
    }

    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Scaffold(
            topBar = {
                TopAppBar(
                    title = { Text(stringResource(if (initial == null) R.string.card_editor_title_new else R.string.card_editor_title_edit)) },
                    navigationIcon = { TextButton(onClick = onClose) { Text(stringResource(R.string.common_cancel)) } },
                    actions = { TextButton(onClick = ::save) { Text(stringResource(R.string.card_editor_save), fontWeight = FontWeight.SemiBold) } },
                )
            },
        ) { padding ->
            Column(
                Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .verticalScroll(rememberScrollState())
                    .imePadding()
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it; if (problem == LocalCardProblem.NAME_EMPTY) problem = null },
                    label = { Text(stringResource(R.string.card_editor_name)) },
                    placeholder = { Text(stringResource(R.string.card_editor_name_hint)) },
                    singleLine = true,
                    isError = problem == LocalCardProblem.NAME_EMPTY,
                    modifier = Modifier.fillMaxWidth(),
                )

                // Read it off a picture, or type it.
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    if (picker.cameraAvailable) {
                        OutlinedButton(onClick = picker.takePhoto, modifier = Modifier.weight(1f)) { Text(stringResource(R.string.photo_take)) }
                    }
                    OutlinedButton(onClick = picker.chooseFromLibrary, modifier = Modifier.weight(1f)) { Text(stringResource(R.string.photo_library)) }
                }
                scanMessage?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = if (scanned) Tone.green else Tone.orange)
                }

                SymbologyPicker(selected = symbology) { symbologyName = it.name; problem = null }

                OutlinedTextField(
                    value = payload,
                    onValueChange = { payload = it; if (problem != null && problem != LocalCardProblem.NAME_EMPTY) problem = null },
                    label = { Text(stringResource(R.string.card_editor_code)) },
                    placeholder = { Text(stringResource(R.string.card_editor_code_hint)) },
                    isError = problem != null && problem != LocalCardProblem.NAME_EMPTY,
                    minLines = 1,
                    maxLines = 4,
                    modifier = Modifier.fillMaxWidth(),
                )
                problem?.let {
                    Text(problemLabel(it), style = MaterialTheme.typography.bodySmall, color = Tone.red)
                }
                if (payload.isNotBlank() && problem == null) {
                    // A preview of exactly what the reader will see.
                    LocalCards.normalisePayload(payload, symbology).getOrNull()?.let { clean ->
                        CheckInCode(
                            LocalCard(id = "preview", name = "", payload = clean, symbology = symbology, createdAtMillis = 0).render(),
                            maxHeight = 180.dp,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }

                OutlinedTextField(
                    value = note,
                    onValueChange = { note = it },
                    label = { Text(stringResource(R.string.card_editor_note)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )

                Text(stringResource(R.string.card_editor_colour), style = MaterialTheme.typography.labelMedium, color = Tone.secondary)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    LocalCards.COLOURS.forEach { hex ->
                        val selected = hex.equals(colour, ignoreCase = true)
                        Box(
                            Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(Color(0xFF000000L or hex.toLong(16)))
                                .border(if (selected) 3.dp else 0.dp, if (selected) MaterialTheme.colorScheme.onSurface else Color.Transparent, CircleShape)
                                .clickable { colour = hex },
                            contentAlignment = Alignment.Center,
                        ) {
                            if (selected) Icon(Icons.Default.Check, contentDescription = null, tint = Color.White, modifier = Modifier.size(18.dp))
                        }
                    }
                }

                Button(onClick = ::save, modifier = Modifier.fillMaxWidth().height(50.dp)) {
                    Text(stringResource(R.string.card_editor_save), style = MaterialTheme.typography.titleMedium)
                }
            }
        }
    }
}

@Composable
private fun SymbologyPicker(selected: Symbology, onSelect: (Symbology) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(stringResource(R.string.card_editor_type), style = MaterialTheme.typography.labelMedium, color = Tone.secondary)
        // Data Matrix is read off a photo but not offered by hand: the Apple
        // apps cannot draw it, and nobody types one in.
        val offered = if (selected in LocalCards.SYMBOLOGIES) LocalCards.SYMBOLOGIES else LocalCards.SYMBOLOGIES + selected
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            offered.forEach { option ->
                val isSelected = option == selected
                Surface(
                    shape = RoundedCornerShape(10.dp),
                    color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainer,
                    contentColor = if (isSelected) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.weight(1f).clickable { onSelect(option) },
                ) {
                    Text(
                        shortSymbologyLabel(option),
                        style = MaterialTheme.typography.labelMedium,
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        modifier = Modifier.padding(vertical = 10.dp, horizontal = 4.dp),
                    )
                }
            }
        }
    }
}

private fun shortSymbologyLabel(symbology: Symbology): String = when (symbology) {
    Symbology.QR -> "QR"
    Symbology.CODE_128 -> "Code 128"
    Symbology.EAN_13 -> "EAN-13"
    Symbology.PDF_417 -> "PDF417"
    Symbology.AZTEC -> "Aztec"
    Symbology.DATA_MATRIX -> "Data Matrix"
    Symbology.TEXT -> "Text"
}

@Composable
private fun problemLabel(problem: LocalCardProblem): String = when (problem) {
    LocalCardProblem.NAME_EMPTY -> stringResource(R.string.card_err_name_empty)
    LocalCardProblem.PAYLOAD_EMPTY -> stringResource(R.string.card_err_code_empty)
    LocalCardProblem.EAN_NOT_DIGITS -> stringResource(R.string.card_err_ean_digits)
    LocalCardProblem.EAN_WRONG_LENGTH -> stringResource(R.string.card_err_ean_length)
    LocalCardProblem.EAN_BAD_CHECK_DIGIT -> stringResource(R.string.card_err_ean_check)
    LocalCardProblem.CODE128_NOT_ASCII -> stringResource(R.string.card_err_code128_ascii)
}
