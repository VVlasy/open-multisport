package app.openmultisport.android.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.CoreEnvironment
import app.openmultisport.android.LoginDeviceMode
import app.openmultisport.android.ProviderChoice
import app.openmultisport.core.provider.demo.DemoBackend

/**
 * Everything that is not the card: which backend to talk to, which device id a
 * login claims, and - against the demo backend - the controls that put the fake
 * account into each state the real one can reach.
 */
@Composable
fun SettingsScreen(viewModel: CardViewModel, onBack: () -> Unit, onSetUpCard: () -> Unit) {
    val context = LocalContext.current
    var provider by remember { mutableStateOf(CoreEnvironment.providerChoice(context)) }
    var deviceMode by remember { mutableStateOf(CoreEnvironment.loginDeviceMode(context)) }
    var photoOverride by remember { mutableStateOf(viewModel.photoStatusOverrideName) }
    // The demo backend is a plain object, so nothing recomposes on its own.
    var demoRevision by remember { mutableIntStateOf(0) }
    var developerMode by remember { mutableStateOf(CoreEnvironment.developerMode(context)) }
    var developerTaps by remember { mutableIntStateOf(0) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text("Settings", style = MaterialTheme.typography.headlineSmall)

        if (developerMode) {
            SectionTitle("Backend")
            Column(Modifier.selectableGroup()) {
                ProviderChoice.entries.forEach { choice ->
                    ChoiceRow(choice.displayName, provider == choice) {
                        provider = choice
                        CoreEnvironment.setProviderChoice(context, choice)
                        viewModel.rebuildClient()
                    }
                }
            }

            SectionTitle("Login device id")
            Column(Modifier.selectableGroup()) {
                LoginDeviceMode.entries.forEach { mode ->
                    ChoiceRow(mode.displayName, deviceMode == mode) {
                        deviceMode = mode
                        viewModel.setLoginDeviceMode(mode)
                    }
                }
            }

            SectionTitle("Photo status override")
            Column(Modifier.selectableGroup()) {
                PHOTO_OVERRIDE_CHOICES.forEach { (label, name) ->
                    ChoiceRow(label, photoOverride == name) {
                        photoOverride = name
                        viewModel.setPhotoStatusOverride(name)
                    }
                }
            }
            Text(
                "Applies to every screen and the watch until set back to the server's answer.",
                style = MaterialTheme.typography.bodySmall,
            )

            OutlinedButton(onClick = onSetUpCard, modifier = Modifier.fillMaxWidth()) {
                Text("Run card setup again")
            }
        }

        if (developerMode && provider == ProviderChoice.DEMO) {
            HorizontalDivider()
            SectionTitle("Demo backend")
            // Keyed on the revision so the lines are re-read after a control
            // runs - the backend is a plain object and cannot notify anyone.
            val cardLine = remember(demoRevision) { DemoBackend.describe(viewModel.installationId) }
            val photoLine = remember(demoRevision) { demoPhotoLabel() }
            val refusing = remember(demoRevision) { DemoBackend.refusePhotoChange }
            Text(cardLine, style = MaterialTheme.typography.bodyMedium)
            Text("Photo: $photoLine", style = MaterialTheme.typography.bodyMedium)

            fun runDemo(change: () -> Unit) {
                change()
                demoRevision++
                viewModel.load(forceRefresh = true)
            }

            OutlinedButton(
                onClick = { runDemo { DemoBackend.moveCardToAnotherDevice() } },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Register card on another device") }
            OutlinedButton(
                onClick = { runDemo { DemoBackend.clearVirtualAccess() } },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Remove card from all devices") }
            OutlinedButton(
                onClick = { runDemo { DemoBackend.refuseNextVisit() } },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Refuse the next visit") }
            OutlinedButton(
                onClick = { runDemo { DemoBackend.approvePhoto() } },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Approve photo") }
            OutlinedButton(
                onClick = { runDemo { DemoBackend.holdPhotoForReview() } },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Put photo back in review") }
            OutlinedButton(
                onClick = { runDemo { DemoBackend.rejectPhoto() } },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Reject photo") }
            OutlinedButton(
                onClick = { runDemo { DemoBackend.refusePhotoChange = !DemoBackend.refusePhotoChange } },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(
                    if (refusing) "Accept photo changes again"
                    else "Refuse the next photo change"
                )
            }
            OutlinedButton(
                onClick = { runDemo { DemoBackend.reset() } },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Reset demo account") }
            Text(
                "Drives the fake account the Demo backend serves, so the card and photo states " +
                    "can be checked without a real one. Card setup here takes any phone number " +
                    "and the code ${DemoBackend.SMS_CODE}.",
                style = MaterialTheme.typography.bodySmall,
            )
        }

        HorizontalDivider()
        Text(
            "Installation id: ${viewModel.installationId}",
            style = MaterialTheme.typography.bodySmall,
            modifier = Modifier.clickable {
                if (developerMode) return@clickable
                developerTaps++
                if (developerTaps >= 10) {
                    developerTaps = 0
                    developerMode = true
                    CoreEnvironment.setDeveloperMode(context, true)
                }
            },
        )

        if (developerMode) {
            TextButton(
                onClick = {
                    developerMode = false
                    CoreEnvironment.setDeveloperMode(context, false)
                },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Hide developer settings") }
        }

        if (viewModel.isSignedIn) {
            Button(onClick = { viewModel.signOut(); onBack() }, modifier = Modifier.fillMaxWidth()) {
                Text("Sign out")
            }
        }
        TextButton(onClick = onBack, modifier = Modifier.fillMaxWidth()) { Text("Back") }
    }
}

/** Label to enum name; null is the server's own answer. */
private val PHOTO_OVERRIDE_CHOICES = listOf(
    "Server's answer" to null,
    "Approved" to "VERIFIED",
    "In review" to "UNVERIFIED",
    "Re-verification" to "REVERIFICATION",
    "Rejected" to "REJECTED",
)

private fun demoPhotoLabel(): String = when (DemoBackend.photoStatus.name) {
    "VERIFIED" -> "Approved"
    "UNVERIFIED" -> "In review"
    "REJECTED" -> "Rejected"
    "REVERIFICATION" -> "Re-verification"
    else -> "Unknown"
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, style = MaterialTheme.typography.titleSmall)
}

@Composable
private fun ChoiceRow(label: String, selected: Boolean, onSelect: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth(),
    ) {
        RadioButton(selected = selected, onClick = onSelect)
        Text(label, style = MaterialTheme.typography.bodyMedium)
    }
}
