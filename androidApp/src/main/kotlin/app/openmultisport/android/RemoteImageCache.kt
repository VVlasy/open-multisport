package app.openmultisport.android

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * A remote image that is kept on disk once it has been seen.
 *
 * Card artwork and the holder photo are a few kilobytes, they change about
 * never, and they are wanted exactly where there is no signal - so they are
 * worth keeping. In the app's files directory rather than its cache: the
 * system may purge caches under disk pressure, and doing that to a card face
 * right before someone holds up their wrist at a turnstile is the whole
 * problem again.
 */
object RemoteImageCache {

    private fun directory(context: Context): File =
        File(context.filesDir, "remote-images").apply { mkdirs() }

    private fun fileFor(context: Context, url: String): File {
        val digest = MessageDigest.getInstance("MD5").digest(url.toByteArray(Charsets.UTF_8))
        return File(directory(context), digest.joinToString("") { "%02x".format(it) })
    }

    fun load(context: Context, url: String): Bitmap? {
        val file = fileFor(context, url)
        if (!file.exists()) return null
        return runCatching { BitmapFactory.decodeFile(file.absolutePath) }.getOrNull()
    }

    /** Fetches and stores, or returns what is stored. Never throws. */
    suspend fun fetch(context: Context, url: String): Bitmap? = withContext(Dispatchers.IO) {
        load(context, url)?.let { return@withContext it }
        runCatching {
            val connection = URL(url).openConnection() as HttpURLConnection
            connection.connectTimeout = 10_000
            connection.readTimeout = 20_000
            try {
                if (connection.responseCode !in 200..299) return@withContext null
                val bytes = connection.inputStream.use { it.readBytes() }
                val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return@withContext null
                fileFor(context, url).writeBytes(bytes)
                decoded
            } finally {
                connection.disconnect()
            }
        }.getOrNull()
    }

    fun clear(context: Context) {
        directory(context).deleteRecursively()
    }
}

/**
 * Draws a remote image from the cache, fetching it once when it is not there,
 * and the placeholder for as long as it is missing. Re-runs when the URL
 * changes, so a load that failed once is retried rather than being a
 * permanent grey box.
 */
@Composable
fun CachedRemoteImage(
    url: String?,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    contentScale: ContentScale = ContentScale.Fit,
    placeholder: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val image by produceState<Bitmap?>(initialValue = null, url) {
        value = url?.let { RemoteImageCache.fetch(context, it) }
    }
    val current = image
    if (current != null) {
        Image(
            bitmap = current.asImageBitmap(),
            contentDescription = contentDescription,
            modifier = modifier,
            contentScale = contentScale,
        )
    } else {
        placeholder()
    }
}
