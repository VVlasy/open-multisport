package app.openmultisport.wear

import android.content.Context
import app.openmultisport.core.store.SecureStore
import app.openmultisport.core.store.StoreKeys
import java.io.File

/**
 * A file-backed SecureStore for the watch's independent auth.
 *
 * Pre-populated with the credentials the phone handed over at transfer time,
 * so the client can sign in on its own; the session it obtains is kept on
 * disk so the next refresh does not have to sign in again. Everything else
 * lives in memory for the length of the call.
 */
class WatchFileStore(context: Context, credentialsJson: String) : SecureStore {

    private val sessionFile = File(context.applicationContext.filesDir, "watch_session.json")
    private val values = mutableMapOf<String, String>()

    init {
        values[StoreKeys.CREDENTIALS] = credentialsJson
        runCatching { if (sessionFile.exists()) values[StoreKeys.SESSION] = sessionFile.readText() }
    }

    override fun read(key: String): String? = values[key]

    override fun write(key: String, value: String) {
        values[key] = value
        if (key == StoreKeys.SESSION) runCatching { sessionFile.writeText(value) }
    }

    override fun delete(key: String) {
        values.remove(key)
        if (key == StoreKeys.SESSION) sessionFile.delete()
    }
}
