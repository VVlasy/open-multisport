package app.openmultisport.core.render

import android.graphics.Bitmap
import android.graphics.Color
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.model.Symbology
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.MultiFormatWriter

/** Draws a check-in code for the phone and the Wear OS app alike. */
object BarcodeRenderer {

    fun bitmap(code: RenderedCode, width: Int, height: Int): Bitmap? {
        val format = code.symbology.toBarcodeFormat() ?: return null
        return runCatching {
            val matrix = MultiFormatWriter().encode(
                code.payload,
                format,
                width,
                height,
                mapOf(EncodeHintType.MARGIN to 1),
            )
            Bitmap.createBitmap(matrix.width, matrix.height, Bitmap.Config.ARGB_8888).also { bitmap ->
                val pixels = IntArray(matrix.width * matrix.height)
                for (y in 0 until matrix.height) {
                    val offset = y * matrix.width
                    for (x in 0 until matrix.width) {
                        pixels[offset + x] = if (matrix.get(x, y)) Color.BLACK else Color.WHITE
                    }
                }
                bitmap.setPixels(pixels, 0, matrix.width, 0, 0, matrix.width, matrix.height)
            }
        }.getOrNull()
    }

    /** True for wide, short symbologies that want a landscape frame. */
    fun isLinear(symbology: Symbology): Boolean =
        symbology == Symbology.CODE_128 || symbology == Symbology.EAN_13 || symbology == Symbology.PDF_417

    private fun Symbology.toBarcodeFormat(): BarcodeFormat? = when (this) {
        Symbology.QR -> BarcodeFormat.QR_CODE
        Symbology.CODE_128 -> BarcodeFormat.CODE_128
        Symbology.PDF_417 -> BarcodeFormat.PDF_417
        Symbology.AZTEC -> BarcodeFormat.AZTEC
        Symbology.EAN_13 -> BarcodeFormat.EAN_13
        Symbology.DATA_MATRIX -> BarcodeFormat.DATA_MATRIX
        Symbology.TEXT -> null
    }
}
