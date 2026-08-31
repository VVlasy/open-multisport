package app.openmultisport.android

import android.content.Context
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.core.sync.WatchSync
import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.Wearable

/**
 * Phone-to-watch push over the Wearable Data Layer.
 *
 * A data item holds one latest value and is delivered whenever the watch next
 * connects - the same "here is the current card" semantics the Apple side gets
 * from `updateApplicationContext`.
 */
class WearSync(context: Context) {

    private val dataClient = Wearable.getDataClient(context.applicationContext)

    fun send(snapshot: CardSnapshot) {
        val request = PutDataMapRequest.create(WatchSync.DATA_PATH).apply {
            dataMap.putInt(WatchSync.VERSION_KEY, WatchSync.PROTOCOL_VERSION)
            dataMap.putString(WatchSync.SNAPSHOT_KEY, SnapshotCodec.encode(snapshot))
            // Without this the Data Layer drops an identical payload, and the
            // watch would never learn that the card was re-checked.
            dataMap.putLong("syncedAt", snapshot.generatedAtMillis)
        }.asPutDataRequest().setUrgent()

        dataClient.putDataItem(request)
    }
}
