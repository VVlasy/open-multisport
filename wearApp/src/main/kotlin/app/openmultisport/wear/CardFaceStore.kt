package app.openmultisport.wear

import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import androidx.wear.tiles.TileService
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import java.io.ByteArrayOutputStream
import java.io.File

/**
 * The little the watch face is allowed to know about the card.
 *
 * The Tile and the complication render from this and nothing else: the
 * masked number, the plan, whether the card is active, and a thumbnail of
 * the artwork. Never the check-in code, which is the one thing worth keeping
 * off a screen anyone can read over your shoulder. Written whenever the card
 * changes and cleared on sign-out, then both surfaces are asked to redraw.
 */
object CardFaceStore {

    data class Summary(val hasCard: Boolean, val number: String, val plan: String, val active: Boolean)

    private fun summaryFile(context: Context) = File(context.filesDir, "cardface.txt")
    private fun artFile(context: Context) = File(context.filesDir, "cardface_art.png")

    fun write(context: Context, summary: Summary, art: Bitmap?) {
        runCatching {
            summaryFile(context).writeText(
                listOf(
                    "hasCard=${summary.hasCard}",
                    "number=${summary.number}",
                    "plan=${summary.plan}",
                    "active=${summary.active}",
                ).joinToString("\n"),
            )
            if (art != null) artFile(context).writeBytes(thumbnail(art)) else artFile(context).delete()
        }
        requestSurfaceUpdates(context)
    }

    fun clear(context: Context) {
        summaryFile(context).delete()
        artFile(context).delete()
        requestSurfaceUpdates(context)
    }

    fun read(context: Context): Summary? {
        val file = summaryFile(context)
        if (!file.exists()) return null
        val map = runCatching {
            file.readLines().mapNotNull { line ->
                val index = line.indexOf('=')
                if (index < 0) null else line.substring(0, index) to line.substring(index + 1)
            }.toMap()
        }.getOrNull() ?: return null
        if (map["hasCard"] != "true") return null
        return Summary(true, map["number"] ?: "", map["plan"] ?: "", map["active"] == "true")
    }

    fun readArt(context: Context): ByteArray? {
        val file = artFile(context)
        return runCatching { if (file.exists()) file.readBytes() else null }.getOrNull()
    }

    /** Changes whenever the face does, so the Tile knows to ask for resources again. */
    fun version(context: Context): String =
        "${summaryFile(context).lastModified()}-${artFile(context).lastModified()}"

    /**
     * The tile renderer decodes the bytes on its own budget, so the art is
     * handed over already thumbnailed: 96 pixels on the long side is plenty
     * for a card drawn at 48dp.
     */
    private fun thumbnail(image: Bitmap, maxSide: Int = 96): ByteArray {
        val longest = maxOf(image.width, image.height)
        val scale = if (longest > maxSide) maxSide.toFloat() / longest else 1f
        val scaled = Bitmap.createScaledBitmap(
            image,
            (image.width * scale).toInt().coerceAtLeast(1),
            (image.height * scale).toInt().coerceAtLeast(1),
            true,
        )
        return ByteArrayOutputStream().use { out ->
            scaled.compress(Bitmap.CompressFormat.PNG, 100, out)
            out.toByteArray()
        }
    }

    /** Asks the Tile and every placed complication to redraw. Cheap; safe to call often. */
    fun requestSurfaceUpdates(context: Context) {
        runCatching { TileService.getUpdater(context).requestUpdate(CardTileService::class.java) }
        runCatching {
            ComplicationDataSourceUpdateRequester
                .create(context, ComponentName(context, CardComplicationService::class.java))
                .requestUpdateAll()
        }
    }
}
