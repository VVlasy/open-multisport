package app.openmultisport.wear

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.Text
import app.openmultisport.core.code.CheckInCodeEngine
import app.openmultisport.core.epochMillis
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.render.BarcodeRenderer
import app.openmultisport.core.sync.WatchSync
import com.google.android.gms.wearable.Wearable
import kotlinx.coroutines.delay

/**
 * The whole point of the project, on the wrist.
 *
 * No network calls happen here. Everything shown came from the phone, and the
 * code itself is recomputed locally from the clock, so the screen is correct at
 * a turnstile in a basement with no signal.
 */
class WearMainActivity : ComponentActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val store = SnapshotStore(applicationContext)
        setContent {
            MaterialTheme {
                WearCardScreen(
                    loadSnapshot = store::read,
                    requestRefresh = ::requestRefreshFromPhone,
                )
            }
        }
    }

    /** Asks the phone for a fresh snapshot; silently does nothing when alone. */
    private fun requestRefreshFromPhone() {
        val nodeClient = Wearable.getNodeClient(applicationContext)
        val messageClient = Wearable.getMessageClient(applicationContext)
        nodeClient.connectedNodes.addOnSuccessListener { nodes ->
            nodes.forEach { node ->
                messageClient.sendMessage(node.id, WatchSync.DATA_PATH + "/request", ByteArray(0))
            }
        }
    }
}

@Composable
private fun WearCardScreen(
    loadSnapshot: () -> CardSnapshot?,
    requestRefresh: () -> Unit,
) {
    var snapshot by remember { mutableStateOf(loadSnapshot()) }
    var code by remember { mutableStateOf<RenderedCode?>(null) }

    LaunchedEffect(Unit) {
        requestRefresh()
        while (true) {
            // Re-read from disk so a push that arrived while on screen shows up.
            val current = loadSnapshot()
            if (current != snapshot) snapshot = current
            code = snapshot?.let { CheckInCodeEngine.render(it.credential, epochMillis()) }
            delay(1_000)
        }
    }

    Column(
        modifier = Modifier.fillMaxSize().padding(6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
    ) {
        val current = code
        if (current == null) {
            Text(
                "Open the app on your phone to send your card here.",
                textAlign = TextAlign.Center,
                style = MaterialTheme.typography.bodySmall,
            )
            Button(onClick = requestRefresh) { Text("Try again") }
        } else {
            WearCode(current)
            Text(
                when {
                    current.isStale -> "Expired"
                    current.secondsRemaining != null -> "${current.secondsRemaining}s"
                    else -> snapshot?.card?.displayNumber ?: ""
                },
                style = MaterialTheme.typography.bodySmall,
            )
            snapshot?.usage?.visitsRemaining?.let {
                Text("$it left", style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@Composable
private fun WearCode(code: RenderedCode) {
    val linear = BarcodeRenderer.isLinear(code.symbology)
    val bitmap = remember(code.payload, code.symbology) {
        BarcodeRenderer.bitmap(code, if (linear) 400 else 300, if (linear) 160 else 300)
    }
    if (bitmap != null) {
        Image(
            bitmap = bitmap.asImageBitmap(),
            contentDescription = "Check-in code",
            modifier = Modifier
                .fillMaxWidth(if (linear) 0.95f else 0.72f)
                .clip(RoundedCornerShape(6.dp))
                .background(Color.White)
                .padding(4.dp),
        )
    } else {
        Text(code.payload, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.titleMedium)
    }
}
