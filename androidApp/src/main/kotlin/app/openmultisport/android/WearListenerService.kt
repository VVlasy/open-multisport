package app.openmultisport.android

import app.openmultisport.link.WearKeys
import com.google.android.gms.wearable.CapabilityInfo
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/**
 * The watch reaching the phone, with or without the phone app open.
 *
 * The system starts this service to deliver a message or a data item, so the
 * whole background round trip - the watch asks, the phone loads and pushes -
 * needs no Activity. Everything is handed to [WearLink], which is where the
 * custody rules live.
 */
class WearListenerService : WearableListenerService() {

    private val link: WearLink get() = WearLink.get(applicationContext)

    /** The live fast path: a request while both are connected. */
    override fun onMessageReceived(event: MessageEvent) {
        val device = WearKeys.deviceIdOf(event.data)
        when (event.path) {
            WearKeys.REQUEST_PATH -> if (link.admit(device)) link.serveSnapshotRequest()
            WearKeys.CHECKIN_PATH -> link.admit(device)
        }
    }

    /** The guaranteed path: the watch's state item, delivered whenever the two next meet. */
    override fun onDataChanged(events: DataEventBuffer) {
        events.forEach { event ->
            if (event.type != DataEvent.TYPE_CHANGED) return@forEach
            val path = event.dataItem.uri.path ?: return@forEach
            if (!path.startsWith(WearKeys.WATCH_STATE_PATH_PREFIX)) return@forEach
            link.handleWatchState(DataMapItem.fromDataItem(event.dataItem).dataMap)
        }
    }

    override fun onCapabilityChanged(info: CapabilityInfo) {
        link.onCapabilityChanged(info)
    }
}
