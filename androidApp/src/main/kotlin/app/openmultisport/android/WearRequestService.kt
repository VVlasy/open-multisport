package app.openmultisport.android

import app.openmultisport.core.sync.WatchSync
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Refreshes and re-pushes the snapshot when the watch asks for one. */
class WearRequestService : WearableListenerService() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onMessageReceived(event: MessageEvent) {
        if (event.path != WatchSync.DATA_PATH + "/request") return
        scope.launch {
            val client = CoreEnvironment.createClient(applicationContext)
            client.reloadSnapshot().snapshot?.let { WearSync(applicationContext).send(it) }
        }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}
