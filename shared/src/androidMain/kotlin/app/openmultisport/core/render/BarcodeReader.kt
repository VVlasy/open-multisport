package app.openmultisport.core.render

import android.graphics.Bitmap
import app.openmultisport.core.model.Symbology
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer

/**
 * Reads a QR code or barcode out of a still picture - a photo of a card, or
 * a screenshot of one - so a person can add it without typing it.
 *
 * A still rather than a viewfinder on purpose: the camera the app already
 * has takes one picture, and a membership card is not a moving target. The
 * same ZXing that draws the codes reads them, so whatever this finds, the
 * card screen can draw back.
 */
object BarcodeReader {

    /** A code found in a picture, in the shape the card editor saves. */
    data class Found(val payload: String, val symbology: Symbology)

    /** The first code found, or null when the picture holds none the app can draw. */
    fun read(bitmap: Bitmap): Found? {
        val decoded = decode(bitmap) ?: decode(downscaled(bitmap)) ?: return null
        val symbology = decoded.barcodeFormat.toSymbology() ?: return null
        return Found(decoded.text, symbology)
    }

    private fun decode(bitmap: Bitmap): com.google.zxing.Result? {
        val width = bitmap.width
        val height = bitmap.height
        val pixels = IntArray(width * height)
        bitmap.getPixels(pixels, 0, width, 0, 0, width, height)
        val source = RGBLuminanceSource(width, height, pixels)
        val reader = MultiFormatReader().apply {
            setHints(
                mapOf(
                    DecodeHintType.TRY_HARDER to true,
                    DecodeHintType.POSSIBLE_FORMATS to listOf(
                        BarcodeFormat.QR_CODE, BarcodeFormat.CODE_128, BarcodeFormat.EAN_13,
                        BarcodeFormat.PDF_417, BarcodeFormat.AZTEC, BarcodeFormat.DATA_MATRIX,
                    ),
                ),
            )
        }
        // Both polarities: a dark-mode screenshot has light modules on dark.
        return runCatching { reader.decodeWithState(BinaryBitmap(HybridBinarizer(source))) }.getOrNull()
            ?: runCatching { reader.decodeWithState(BinaryBitmap(HybridBinarizer(source.invert()))) }.getOrNull()
    }

    /** A twelve-megapixel photo is slower to read and no easier; ZXing likes ~1500px. */
    private fun downscaled(bitmap: Bitmap): Bitmap {
        val longest = maxOf(bitmap.width, bitmap.height)
        if (longest <= 1600) return bitmap
        val scale = 1600f / longest
        return Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt(), (bitmap.height * scale).toInt(), true)
    }

    private fun BarcodeFormat.toSymbology(): Symbology? = when (this) {
        BarcodeFormat.QR_CODE -> Symbology.QR
        BarcodeFormat.CODE_128 -> Symbology.CODE_128
        BarcodeFormat.EAN_13 -> Symbology.EAN_13
        BarcodeFormat.PDF_417 -> Symbology.PDF_417
        BarcodeFormat.AZTEC -> Symbology.AZTEC
        BarcodeFormat.DATA_MATRIX -> Symbology.DATA_MATRIX
        else -> null
    }
}
