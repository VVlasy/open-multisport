package app.openmultisport.wear

import app.openmultisport.link.WearKeys
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.WearableListenerService

/**
 * The phone reaching the watch, with or without the watch app open.
 *
 * The system starts this to deliver a data item, so a card or a revoke
 * lands on disk while the wrist is down - and the next raise finds it
 * there. Everything is handed to [WatchReceiver], which holds the rules.
 */
class WearListenerService : WearableListenerService() {

    override fun onDataChanged(events: DataEventBuffer) {
        val receiver = WatchReceiver(applicationContext)
        events.forEach { event ->
            if (event.type != DataEvent.TYPE_CHANGED) return@forEach
            val path = event.dataItem.uri.path ?: return@forEach
            when {
                path == WearKeys.CARD_PATH ->
                    receiver.handle(DataMapItem.fromDataItem(event.dataItem).dataMap)
                // Language and look alone, with no card in them.
                // The person's own cards and which one opens first.
                path == WearKeys.WALLET_PATH ->
                    receiver.adoptWallet(DataMapItem.fromDataItem(event.dataItem).dataMap)
                path == WearKeys.PREFERENCES_PATH ->
                    receiver.adoptPreferences(DataMapItem.fromDataItem(event.dataItem).dataMap)
            }
        }
    }
}
