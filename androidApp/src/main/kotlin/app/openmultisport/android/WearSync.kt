package app.openmultisport.android

import android.content.Context
import app.openmultisport.core.model.CardLocation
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

    /**
     * Tells the watch this card is not its to show any more.
     *
     * Not sending anything would be worse than useless: the watch keeps the
     * last snapshot on disk precisely so it works at a turnstile with the phone
     * out of range, so silence leaves a code on the wrist that the reader will
     * now refuse. Same contract as the Apple side's revoke.
     */
    fun revoke() {
        val request = PutDataMapRequest.create(WatchSync.DATA_PATH).apply {
            dataMap.putInt(WatchSync.VERSION_KEY, WatchSync.PROTOCOL_VERSION)
            dataMap.putString(WatchSync.REVOKE_KEY, CardLocation.REVOKED.name)
            // The Data Layer drops a byte-identical item, and a revoke carries
            // no timestamp of its own. A process-lifetime counter is not enough
            // here: it restarts at zero, so the first revoke after a relaunch
            // could match an earlier one exactly and be coalesced away - losing
            // the one instruction that must always land.
            dataMap.putLong("syncedAt", System.currentTimeMillis())
        }.asPutDataRequest().setUrgent()

        dataClient.putDataItem(request)
    }
}
