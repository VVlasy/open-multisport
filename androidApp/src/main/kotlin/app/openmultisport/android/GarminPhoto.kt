package app.openmultisport.android

import android.graphics.Bitmap

/**
 * The member's photo and the card's art as the Garmin takes them: raw RGB332
 * pixels, one byte each, centred and filled from the source. The photo is a
 * square of [SIDE]; the art the 42:27 the Wear profile draws it at.
 *
 * Connect IQ gives a watch app no image decoder, and the SDK's messages carry
 * byte arrays, so the pixels go across as they will be painted. 96x96 is
 * 9 KB - under the watch's 32 KB per stored value, a few seconds over Garmin
 * Connect - and about the size it is drawn at on the card page. The watch
 * side is garminApp/source/Avatar.mc; the iPhone's twin is GarminPhoto.swift.
 */
object GarminPhoto {

    const val SIDE: Int = 96
    const val ART_WIDTH: Int = 90
    const val ART_HEIGHT: Int = 58

    fun fields(image: Bitmap): Map<String, Any> =
        mapOf("photo" to encode(image, SIDE, SIDE), "photoW" to SIDE, "photoH" to SIDE)

    fun artFields(image: Bitmap): Map<String, Any> =
        mapOf("art" to encode(image, ART_WIDTH, ART_HEIGHT), "artW" to ART_WIDTH, "artH" to ART_HEIGHT)

    fun encode(image: Bitmap, width: Int, height: Int): ByteArray {
        val square = centredFill(image, width, height)
        val pixels = IntArray(width * height)
        square.getPixels(pixels, 0, width, 0, 0, width, height)
        val out = ByteArray(width * height)
        for (i in pixels.indices) {
            val p = pixels[i]
            val r = (p shr 16) and 0xFF
            val g = (p shr 8) and 0xFF
            val b = p and 0xFF
            out[i] = (((r shr 5) shl 5) or ((g shr 5) shl 2) or (b shr 6)).toByte()
        }
        return out
    }

    // Scaled to fill [width] x [height], the overflow cropped from the middle.
    private fun centredFill(image: Bitmap, width: Int, height: Int): Bitmap {
        val cropW: Int
        val cropH: Int
        if (image.width * height > image.height * width) {
            cropH = image.height
            cropW = (image.height.toLong() * width / height).toInt().coerceIn(1, image.width)
        } else {
            cropW = image.width
            cropH = (image.width.toLong() * height / width).toInt().coerceIn(1, image.height)
        }
        val cropped = Bitmap.createBitmap(image, (image.width - cropW) / 2, (image.height - cropH) / 2, cropW, cropH)
        return Bitmap.createScaledBitmap(cropped, width, height, true)
    }
}
