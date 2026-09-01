package app.openmultisport.wear

import android.content.Context
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.SnapshotCodec
import java.io.File

/**
 * The watch's copy of the card, on disk.
 *
 * Written the moment a snapshot arrives so the card is on screen at the next
 * launch before the Data Layer has even connected. That is the difference
 * between a watch app that is useful at a turnstile and one that spins.
 */
class SnapshotStore(context: Context) {

    private val file = File(context.applicationContext.filesDir, "snapshot.json")

    fun read(): CardSnapshot? =
        runCatching { if (file.exists()) SnapshotCodec.decode(file.readText()) else null }.getOrNull()

    fun write(json: String) {
        runCatching { file.writeText(json) }
    }

    /** Forgets the card. The screen falls back to "send it from your phone". */
    fun clear() {
        runCatching { file.delete() }
    }
}
