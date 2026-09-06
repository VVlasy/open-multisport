package app.openmultisport.wear

import android.app.PendingIntent
import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.MonochromaticImage
import androidx.wear.watchface.complications.data.MonochromaticImageComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.SmallImage
import androidx.wear.watchface.complications.data.SmallImageComplicationData
import androidx.wear.watchface.complications.data.SmallImageType
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingComplicationDataSourceService

/**
 * A watch-face complication that opens the app, the Wear counterpart of
 * `CardComplication.swift`.
 *
 * Same rule as the Tile: nothing here that matters. The plan, the masked
 * number and the mark are what a face may show; the code is one tap away.
 * Updated on request only - the watch app asks for a redraw whenever the card
 * changes - so the whole background budget is left for the check-in.
 */
class CardComplicationService : SuspendingComplicationDataSourceService() {

    override fun getPreviewData(type: ComplicationType): ComplicationData? =
        build(type, CardFaceStore.Summary(hasCard = true, number = "8349 4289", plan = "Silver", active = true), art = null)

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? =
        build(request.complicationType, CardFaceStore.read(this), CardFaceStore.readArt(this))

    private fun build(type: ComplicationType, summary: CardFaceStore.Summary?, art: ByteArray?): ComplicationData? {
        val tap = PendingIntent.getActivity(
            this,
            0,
            Intent(this, WearMainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val appName = getString(R.string.app_title)
        val description = PlainComplicationText.Builder(appName).build()
        val logoIcon = Icon.createWithResource(this, R.drawable.logo_mark)
        val logo = MonochromaticImage.Builder(logoIcon).build()
        val artIcon = art?.let { bytes -> BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.let(Icon::createWithBitmap) }

        return when (type) {
            ComplicationType.SHORT_TEXT -> ShortTextComplicationData.Builder(
                PlainComplicationText.Builder(summary?.plan?.takeIf { it.isNotEmpty() } ?: getString(R.string.tab_card)).build(),
                description,
            )
                .setMonochromaticImage(logo)
                .setTapAction(tap)
                .build()

            ComplicationType.LONG_TEXT -> LongTextComplicationData.Builder(
                PlainComplicationText.Builder(
                    summary?.number?.takeIf { it.isNotEmpty() } ?: getString(R.string.tile_open_card),
                ).build(),
                description,
            )
                .setTitle(PlainComplicationText.Builder(summary?.plan?.takeIf { it.isNotEmpty() } ?: appName).build())
                .setMonochromaticImage(logo)
                .setSmallImage(SmallImage.Builder(artIcon ?: logoIcon, if (artIcon != null) SmallImageType.PHOTO else SmallImageType.ICON).build())
                .setTapAction(tap)
                .build()

            ComplicationType.SMALL_IMAGE -> SmallImageComplicationData.Builder(
                SmallImage.Builder(artIcon ?: logoIcon, if (artIcon != null) SmallImageType.PHOTO else SmallImageType.ICON).build(),
                description,
            )
                .setTapAction(tap)
                .build()

            ComplicationType.MONOCHROMATIC_IMAGE -> MonochromaticImageComplicationData.Builder(logo, description)
                .setTapAction(tap)
                .build()

            else -> null
        }
    }
}
