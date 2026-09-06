package app.openmultisport.link

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.ByteArrayOutputStream

/**
 * The holder's photo and the card artwork, small enough to ride along with the
 * card.
 *
 * They travel inside the Data Layer item as assets rather than being fetched
 * by the watch, because the watch never calls the network - and a photo that
 * only appears when there is signal is no use at the one moment anyone wants
 * it, which is a member of staff looking from the wrist to the face in front
 * of them. Downscaled hard: a watch shows the face at about 60dp.
 */
object WatchImages {

    /** Longest edge, in pixels. */
    const val MAX_SIDE: Int = 180

    fun encode(image: Bitmap, maxSide: Int = MAX_SIDE, quality: Int = 70): ByteArray {
        val longest = maxOf(image.width, image.height)
        val scaled = if (longest > maxSide) {
            val scale = maxSide.toFloat() / longest
            Bitmap.createScaledBitmap(
                image,
                (image.width * scale).toInt().coerceAtLeast(1),
                (image.height * scale).toInt().coerceAtLeast(1),
                true,
            )
        } else {
            image
        }
        return ByteArrayOutputStream().use { out ->
            scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
            out.toByteArray()
        }
    }

    fun decode(bytes: ByteArray?): Bitmap? {
        if (bytes == null || bytes.isEmpty()) return null
        return runCatching { BitmapFactory.decodeByteArray(bytes, 0, bytes.size) }.getOrNull()
    }
}
