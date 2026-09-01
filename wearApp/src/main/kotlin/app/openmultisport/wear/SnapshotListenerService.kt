package app.openmultisport.wear

import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.sync.WatchSync
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.WearableListenerService

/** Receives snapshots pushed by the phone and persists them for offline use. */
class SnapshotListenerService : WearableListenerService() {

    override fun onDataChanged(events: DataEventBuffer) {
        val store = SnapshotStore(applicationContext)
        events.forEach { event ->
            if (event.type != DataEvent.TYPE_CHANGED) return@forEach
            if (event.dataItem.uri.path != WatchSync.DATA_PATH) return@forEach

            val map = DataMapItem.fromDataItem(event.dataItem).dataMap

            // Before the version guard, deliberately. A revoke carries no
            // snapshot - the card has moved off this pair - and it is the one
            // instruction that must never be dropped, because dropping it
            // leaves a live code on a wrist that is no longer entitled to one.
            // The version rule exists to stop a payload being half-read; a
            // revoke has nothing to read.
            if (map.getString(WatchSync.REVOKE_KEY) == CardLocation.REVOKED.name) {
                store.clear()
                return@forEach
            }

            val version = map.getInt(WatchSync.VERSION_KEY, WatchSync.PROTOCOL_VERSION)
            // A newer phone build: keep what we have rather than half-read it.
            if (version > WatchSync.PROTOCOL_VERSION) return@forEach

            map.getString(WatchSync.SNAPSHOT_KEY)?.let(store::write)
        }
    }
}
