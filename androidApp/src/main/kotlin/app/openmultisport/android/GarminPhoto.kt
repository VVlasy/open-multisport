package app.openmultisport.android

import android.graphics.Bitmap

/**
 * The member's photo as the Garmin takes it: a square of raw RGB332 pixels,
 * one byte each, [SIDE] a side, centred and filled from the source.
 *
 * Connect IQ gives a watch app no image decoder, and the SDK's messages carry
 * byte arrays, so the pixels go across as they will be painted. 96x96 is
 * 9 KB - under the watch's 32 KB per stored value, a few seconds over Garmin
 * Connect - and about the size it is drawn at on the card page. The watch
 * side is garminApp/source/Avatar.mc; the iPhone's twin is GarminPhoto.swift.
 */
object GarminPhoto {

    const val SIDE: Int = 96

    fun fields(image: Bitmap): Map<String, Any> =
        mapOf("photo" to encode(image), "photoW" to SIDE, "photoH" to SIDE)

    fun encode(image: Bitmap, side: Int = SIDE): ByteArray {
        val square = centredSquare(image, side)
        val pixels = IntArray(side * side)
        square.getPixels(pixels, 0, side, 0, 0, side, side)
        val out = ByteArray(side * side)
        for (i in pixels.indices) {
            val p = pixels[i]
            val r = (p shr 16) and 0xFF
            val g = (p shr 8) and 0xFF
            val b = p and 0xFF
            out[i] = (((r shr 5) shl 5) or ((g shr 5) shl 2) or (b shr 6)).toByte()
        }
        return out
    }

    private fun centredSquare(image: Bitmap, side: Int): Bitmap {
        val s = minOf(image.width, image.height)
        val cropped = Bitmap.createBitmap(image, (image.width - s) / 2, (image.height - s) / 2, s, s)
        return Bitmap.createScaledBitmap(cropped, side, side, true)
    }
}
