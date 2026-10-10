package app.openmultisport.wear.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material3.AppScaffold
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import androidx.wear.compose.material3.TimeText
import app.openmultisport.wear.WatchCardModel
import java.text.DateFormat
import java.util.Date

private val Dim = Color(0xFFB0B0B0)

/**
 * The developer's page, behind the phone's developer mode: what this watch
 * holds and whether the phone is in reach, and the watch's own request to
 * the server, with its answer. English only - it is a tool, not a screen.
 */
@Composable
fun DeveloperScreen(model: WatchCardModel, state: WatchCardModel.UiState, onBack: () -> Unit) {
    val scrollState = rememberScrollState()
    AppScaffold(timeText = { TimeText() }) {
        ScreenScaffold(scrollState = scrollState) { padding ->
            Column(
                modifier = Modifier.fillMaxSize().verticalScroll(scrollState).padding(padding).padding(horizontal = 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Spacer(Modifier.height(18.dp))
                Text("Developer", fontWeight = FontWeight.SemiBold)
                Button(onClick = { model.testServer() }) { Text("Test server connection", fontSize = 12.sp) }
                state.serverTest?.let { Text(it, fontSize = 11.sp, color = Dim, textAlign = TextAlign.Center) }
                Fact("Card", if (state.isTransferred) "on this watch" else "mirror of phone")
                Fact("Phone", state.phonePresence.name.lowercase())
                Fact("Lease valid", if (state.isLeaseValid) "yes" else "no")
                Fact("Lease until", state.leaseExpiresAtMillis?.let(::clock) ?: "none")
                Fact("Elsewhere", if (state.isCardElsewhere) "yes" else "no")
                Fact("Revoked", if (state.isRevoked) "yes" else "no")
                state.snapshot?.card?.displayNumber?.let { Fact("Card number", it) }
                state.snapshot?.generatedAtMillis?.let { Fact("Snapshot", clock(it)) }
                state.nextCodeRefreshAtMillis?.let { Fact("Next code", clock(it)) }
                Button(onClick = onBack) { Text("Back", fontSize = 12.sp) }
                Spacer(Modifier.height(18.dp))
            }
        }
    }
}

@Composable
private fun Fact(name: String, value: String) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(name, fontSize = 10.sp, color = Dim)
        Text(value, fontSize = 12.sp, textAlign = TextAlign.Center)
    }
}

private fun clock(millis: Long): String =
    DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(millis))
