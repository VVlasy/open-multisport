package app.openmultisport.android

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.ui.CardSetupFlow
import app.openmultisport.android.ui.SettingsScreen
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.model.UsageSummary
import app.openmultisport.core.model.Visit
import app.openmultisport.core.render.BarcodeRenderer
import java.text.DateFormat
import java.util.Date

class MainActivity : ComponentActivity() {

    private val viewModel: CardViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                Scaffold { padding ->
                    Column(Modifier.padding(padding)) {
                        AppScreen(viewModel)
                    }
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        viewModel.load()
    }
}

/**
 * Three screens and no navigation library: the app has one card, one settings
 * page and one setup flow, and a route enum says which is on top. A back stack
 * would be machinery for a graph that has no branches.
 */
private enum class Route { CARD, SETTINGS, SETUP }

@Composable
private fun AppScreen(viewModel: CardViewModel) {
    val status by viewModel.status.collectAsStateWithLifecycle()
    var route by remember { mutableStateOf(Route.CARD) }

    LaunchedEffect(Unit) { viewModel.load() }

    if (status is CardViewModel.Status.NeedsSignIn) {
        SignInScreen(viewModel)
        return
    }

    when (route) {
        Route.CARD -> CardScreen(
            viewModel = viewModel,
            onSettings = { route = Route.SETTINGS },
            onSetUpCard = { route = Route.SETUP },
        )
        Route.SETTINGS -> SettingsScreen(
            viewModel = viewModel,
            onBack = { route = Route.CARD },
            onSetUpCard = { route = Route.SETUP },
        )
        Route.SETUP -> CardSetupFlow(viewModel) { route = Route.CARD }
    }
}

@Composable
private fun SignInScreen(viewModel: CardViewModel) {
    var identifier by remember { mutableStateOf("") }
    var secret by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = Modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
    ) {
        Text("Sign in", style = MaterialTheme.typography.headlineSmall)
        OutlinedTextField(
            value = identifier,
            onValueChange = { identifier = it },
            label = { Text("Email") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = secret,
            onValueChange = { secret = it },
            label = { Text("Password") },
            singleLine = true,
            visualTransformation = PasswordVisualTransformation(),
            modifier = Modifier.fillMaxWidth(),
        )
        error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        Button(
            onClick = { viewModel.signIn(identifier, secret) { error = it } },
            enabled = identifier.isNotBlank() && secret.isNotBlank(),
            modifier = Modifier.fillMaxWidth(),
        ) { Text("Sign in") }
        Text(
            "The token is kept in the Android Keystore. Nothing is sent anywhere else.",
            style = MaterialTheme.typography.bodySmall,
        )
    }
}

@Composable
private fun CardScreen(
    viewModel: CardViewModel,
    onSettings: () -> Unit,
    onSetUpCard: () -> Unit,
) {
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val code by viewModel.code.collectAsStateWithLifecycle()
    val status by viewModel.status.collectAsStateWithLifecycle()
    val setupState by viewModel.setupState.collectAsStateWithLifecycle()
    val failedVisit by viewModel.failedVisit.collectAsStateWithLifecycle()

    val heldHere = setupState == CardViewModel.SetupState.HELD

    // Polls only while this screen is in front and the app is resumed, the
    // way the official app's loop runs only while its code page is open.
    LifecycleResumeEffect(Unit) {
        viewModel.startFailedVisitPolling()
        onPauseOrDispose { viewModel.stopFailedVisitPolling() }
    }

    failedVisit?.let { refused ->
        // A dialog over the code, not instead of it: the official app swaps
        // its QR for a red box, but a code that is gone cannot be tried again
        // at the desk while the reason is read.
        AlertDialog(
            onDismissRequest = viewModel::dismissFailedVisit,
            confirmButton = {
                TextButton(onClick = viewModel::dismissFailedVisit) { Text("OK") }
            },
            title = { Text(refused.title.ifBlank { "Check-in refused" }) },
            text = { Text(refused.content) },
        )
    }

    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        when (val current = status) {
            is CardViewModel.Status.Loading -> CircularProgressIndicator()
            is CardViewModel.Status.Offline -> Text(current.message, color = MaterialTheme.colorScheme.tertiary)
            is CardViewModel.Status.Failed -> Text(current.message, color = MaterialTheme.colorScheme.error)
            else -> Unit
        }

        // A card registered somewhere else, or nowhere, must not read as valid:
        // no code, and no card details behind it either.
        if (snapshot != null && !heldHere) {
            SetupPanel(setupState, onSetUpCard)
        } else {
            code?.let { CheckInCode(it) }
            snapshot?.let { CardDetails(it) }
            snapshot?.usage?.let { UsageBlock(it) }
        }

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = { viewModel.load(forceRefresh = true) }) { Text("Refresh") }
            if (heldHere) {
                TextButton(onClick = { viewModel.syncToWatch() }) { Text("Send to watch") }
            }
            TextButton(onClick = onSettings) { Text("Settings") }
        }

        if (heldHere) {
            snapshot?.recentVisits?.takeIf { it.isNotEmpty() }?.let { visits ->
                Text("Recent visits", style = MaterialTheme.typography.titleMedium)
                LazyColumn(Modifier.fillMaxWidth().height(240.dp)) {
                    items(visits, key = { it.id }) { VisitRow(it) }
                }
            }
        }
    }
}

/**
 * Stands in for the code when the virtual card is not registered to this phone.
 * Two ways to get here, and they read differently: the card was activated
 * somewhere else, or it has never been set up at all.
 */
@Composable
private fun SetupPanel(state: CardViewModel.SetupState, onSetUpCard: () -> Unit) {
    val elsewhere = state == CardViewModel.SetupState.ELSEWHERE
    Card(Modifier.fillMaxWidth()) {
        Column(
            Modifier.fillMaxWidth().padding(18.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                if (elsewhere) "Card is on another device" else "Set up your virtual card",
                style = MaterialTheme.typography.titleMedium,
            )
            Text(
                if (elsewhere) {
                    "Your card is registered to a different phone, so this one and its watch " +
                        "both stay dark. Setting it up here moves it, and the other device " +
                        "stops working."
                } else {
                    "Confirm your phone number to activate the card on this phone."
                },
                style = MaterialTheme.typography.bodySmall,
                textAlign = TextAlign.Center,
                color = if (elsewhere) MaterialTheme.colorScheme.error
                else MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(onClick = onSetUpCard) { Text("Set up on this phone") }
        }
    }
}

@Composable
private fun CheckInCode(code: RenderedCode) {
    val size = if (BarcodeRenderer.isLinear(code.symbology)) 600 to 240 else 600 to 600
    val bitmap = remember(code.payload, code.symbology) {
        BarcodeRenderer.bitmap(code, size.first, size.second)
    }

    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        if (bitmap != null) {
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = "Check-in code",
                modifier = Modifier
                    .fillMaxWidth(if (BarcodeRenderer.isLinear(code.symbology)) 0.95f else 0.75f)
                    .clip(RoundedCornerShape(8.dp))
                    .background(Color.White)
                    .padding(8.dp),
            )
        } else {
            Text(code.payload, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.headlineSmall)
        }
        Spacer(Modifier.height(6.dp))
        val remaining = code.secondsRemaining
        Text(
            when {
                code.isStale -> "Expired - refresh for a new code"
                remaining != null -> "New code in ${remaining}s"
                else -> "This code does not expire"
            },
            style = MaterialTheme.typography.bodySmall,
        )
    }
}

@Composable
private fun CardDetails(snapshot: CardSnapshot) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp)) {
            Text(
                snapshot.card.holderName ?: snapshot.member?.displayName ?: "Card",
                style = MaterialTheme.typography.titleMedium,
            )
            snapshot.card.displayNumber?.let {
                Text(it, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium)
            }
            Text(
                listOfNotNull(snapshot.card.status.name, snapshot.card.planName).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
            )
        }
    }
}

@Composable
private fun UsageBlock(usage: UsageSummary) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp)) {
            val allowed = usage.visitsAllowed
            Text(
                if (allowed != null) "${usage.visitsUsed} of $allowed this period"
                else "${usage.visitsUsed} visits this period",
                style = MaterialTheme.typography.bodyMedium,
            )
            if (allowed != null && allowed > 0) {
                Spacer(Modifier.height(6.dp))
                LinearProgressIndicator(
                    progress = { usage.visitsUsed.toFloat() / allowed.toFloat() },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun VisitRow(visit: Visit) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column {
            Text(visit.facilityName, style = MaterialTheme.typography.bodyMedium)
            Text(
                listOfNotNull(visit.facilityCity, visit.serviceName).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
            )
        }
        Text(
            DateFormat.getDateInstance(DateFormat.SHORT).format(Date(visit.enteredAtMillis)),
            style = MaterialTheme.typography.bodySmall,
        )
    }
}
