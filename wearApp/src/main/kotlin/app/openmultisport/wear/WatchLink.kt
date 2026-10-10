package app.openmultisport.wear

import android.content.Context
import android.net.Uri
import app.openmultisport.core.sync.WatchSync
import app.openmultisport.link.WearKeys
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.DataClient
import com.google.android.gms.wearable.DataMap
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.Node
import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import kotlinx.coroutines.tasks.await

/**
 * The watch speaking to the phone.
 *
 * Two ways, for two needs. A message is the live fast path while the phone is
 * connected - and fails outright when it is not. The watch's own state item
 * is the guaranteed one: it says who this watch is, what custody it believes,
 * that it is alive, and whether it wants a snapshot; the Data Layer hands it
 * over whenever the two next meet, with no app open on either side. The phone
 * reads the hand-off acknowledgements out of it, so it is written on every
 * custody change and on every launch.
 */
class WatchLink(context: Context) {

    private val app = context.applicationContext
    private val dataClient = Wearable.getDataClient(app)
    private val messageClient = Wearable.getMessageClient(app)
    private val nodeClient = Wearable.getNodeClient(app)
    private val capabilityClient = Wearable.getCapabilityClient(app)
    private val store = WearStore(app)

    /**
     * @param custody the [app.openmultisport.core.model.CardLocation] name, or
     * `WatchSync.SIGNED_OUT`, this watch currently believes.
     * @param custodyAt the stamp of the newest custody instruction applied -
     * the phone matches a pending hand-off against it.
     * @param wantsSnapshot true for a mirror asking to be refreshed.
     */
    suspend fun publishState(custody: String, custodyAt: Long, wantsSnapshot: Boolean) {
        val now = System.currentTimeMillis()
        val request = PutDataMapRequest.create(WearKeys.WATCH_STATE_PATH_PREFIX + store.deviceId()).apply {
            dataMap.putInt(WatchSync.VERSION_KEY, WatchSync.PROTOCOL_VERSION)
            dataMap.putString(WearKeys.DEVICE, store.deviceId())
            dataMap.putString(WatchSync.CUSTODY_KEY, custody)
            dataMap.putLong(WatchSync.CUSTODY_AT_KEY, custodyAt)
            dataMap.putLong(WearKeys.CHECKIN_AT, now)
            dataMap.putBoolean(WearKeys.WANTS_SNAPSHOT, wantsSnapshot)
            if (wantsSnapshot) dataMap.putLong(WearKeys.REQUESTED_AT, now)
            // The id going home after a reclaim, for as long as the phone has
            // not shown it has it. The one time the id crosses this way.
            store.readReturnOutbox()?.let { dataMap.putString(WatchSync.RETURNED_ID_KEY, it) }
        }.asPutDataRequest().setUrgent()
        runCatching { dataClient.putDataItem(request).await() }
    }

    /**
     * What the phone last put in the retained card item, and any revoke
     * addressed to this watch. The listener hears changes as they happen;
     * this is for the launch that happened after the change - a watch app
     * installed after the phone synced, say. Replays are harmless: the stamp
     * guard drops stale custody, the forward-only guard drops stale snapshots.
     */
    suspend fun readRetainedItems(): List<DataMap> {
        val items = mutableListOf<DataMap>()
        for (path in listOf(WearKeys.CARD_PATH, WearKeys.REVOKE_PATH_PREFIX + store.deviceId())) {
            val uri = Uri.Builder().scheme(PutDataRequest.WEAR_URI_SCHEME).authority("*").path(path).build()
            val buffer = runCatching { dataClient.getDataItems(uri, DataClient.FILTER_LITERAL).await() }.getOrNull() ?: continue
            try {
                for (item in buffer) items += DataMapItem.fromDataItem(item.freeze()).dataMap
            } finally {
                buffer.release()
            }
        }
        return items
    }

    /** The live request. @return whether a connected phone was reached. */
    suspend fun requestSnapshotNow(): Boolean {
        val nodes = phoneNodes()
        if (nodes.isEmpty()) return false
        var reached = false
        for (node in nodes) {
            runCatching {
                messageClient.sendMessage(node.id, WearKeys.REQUEST_PATH, WearKeys.requestBody(store.deviceId())).await()
                reached = true
            }
        }
        return reached
    }

    /** "I am still here." Live only; the state item is the queued version. */
    suspend fun sendCheckIn() {
        for (node in phoneNodes()) {
            runCatching {
                messageClient.sendMessage(node.id, WearKeys.CHECKIN_PATH, WearKeys.requestBody(store.deviceId())).await()
            }
        }
    }

    /**
     * Whether the phone is connected right now. On Wear OS this really does
     * mean the paired phone is in range, unlike the iPhone side of
     * WatchConnectivity - which is why the watch can hide its code in mirror
     * mode and the phone does not try to.
     */
    suspend fun isPhoneConnected(): Boolean = phoneNodes().isNotEmpty()

    private suspend fun phoneNodes(): List<Node> {
        val withApp = runCatching {
            capabilityClient.getCapability(WearKeys.PHONE_CAPABILITY, CapabilityClient.FILTER_REACHABLE).await().nodes
        }.getOrNull()
        if (!withApp.isNullOrEmpty()) return withApp.toList()
        // A phone without the capability answered is still a phone: the
        // capability query can lag a connection by a moment.
        return runCatching { nodeClient.connectedNodes.await() }.getOrDefault(emptyList())
    }
}
