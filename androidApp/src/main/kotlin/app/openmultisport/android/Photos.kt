package app.openmultisport.android

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.media.FaceDetector
import android.net.Uri
import android.os.Build
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.ceil

/** Loading a picked or captured photo into a bitmap the app can keep. */
object Photos {

    /**
     * Decodes [uri] to at most [maxSide] pixels on its longest edge, the right
     * way up. Camera output is commonly 4000 pixels across and rotated by an
     * EXIF tag; `ImageDecoder` handles both, and older releases fall back to a
     * sampled decode.
     */
    suspend fun load(context: Context, uri: Uri, maxSide: Int = 1600): Bitmap? = withContext(Dispatchers.IO) {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val source = ImageDecoder.createSource(context.contentResolver, uri)
                ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    val longest = maxOf(info.size.width, info.size.height)
                    if (longest > maxSide) {
                        decoder.setTargetSampleSize(ceil(longest / maxSide.toDouble()).toInt())
                    }
                    // A software bitmap: it has to be compressed to JPEG and
                    // scanned for a face, neither of which a hardware one allows.
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                }
            } else {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
                val longest = maxOf(bounds.outWidth, bounds.outHeight)
                val sample = if (longest > maxSide) ceil(longest / maxSide.toDouble()).toInt() else 1
                val options = BitmapFactory.Options().apply { inSampleSize = sample }
                context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
            }
        }.getOrNull()
    }
}

/**
 * Deciding whether a photo has a face in it.
 *
 * Advisory only: the reader is a human reviewer, not this detector. A picture
 * with no face found is warned about, never blocked outright - nowhere in the
 * app does this answer stop a photo being submitted.
 *
 * The platform's own `FaceDetector`, which has shipped since the first
 * release, so there is no ML Kit dependency to carry for one sentence of
 * warning. It wants an RGB_565 bitmap of even width, and it is not fast, so
 * the photo is scaled down first.
 */
object FaceCheck {

    /**
     * `UNAVAILABLE` exists because the check can fail to run at all, and
     * reporting that as "no face" accuses a photo of something nobody looked for.
     */
    enum class Result { FOUND, NOT_FOUND, UNAVAILABLE }

    suspend fun check(image: Bitmap): Result = withContext(Dispatchers.Default) {
        runCatching {
            val targetWidth = 480
            val scale = if (image.width > targetWidth) targetWidth.toFloat() / image.width else 1f
            var width = (image.width * scale).toInt().coerceAtLeast(2)
            if (width % 2 == 1) width -= 1
            val height = (image.height * scale).toInt().coerceAtLeast(2)
            val scaled = Bitmap.createScaledBitmap(image, width, height, true)
            val rgb565 = scaled.copy(Bitmap.Config.RGB_565, false) ?: return@withContext Result.UNAVAILABLE
            val faces = arrayOfNulls<FaceDetector.Face>(1)
            val found = FaceDetector(rgb565.width, rgb565.height, 1).findFaces(rgb565, faces)
            if (found > 0) Result.FOUND else Result.NOT_FOUND
        }.getOrElse { Result.UNAVAILABLE }
    }
}
