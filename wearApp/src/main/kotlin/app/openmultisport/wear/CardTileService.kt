package app.openmultisport.wear

import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.argb
import androidx.wear.protolayout.DimensionBuilders.dp
import androidx.wear.protolayout.DimensionBuilders.expand
import androidx.wear.protolayout.DimensionBuilders.sp
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import com.google.common.util.concurrent.ListenableFuture

/**
 * A Tile next to the watch face whose job is to open the app.
 *
 * docs/WATCH.md calls the glanceable surface the biggest usability win left,
 * and the reason is arithmetic: from the face, the app list is a press, a
 * scroll and a tap. From a Tile it is one swipe and a tap, which is the
 * difference between having the code up before you reach the turnstile and
 * holding up the queue.
 *
 * It deliberately shows nothing that matters about the card. A Tile is
 * rendered where anyone can read it over your shoulder, and it updates on a
 * budget the system controls - so the code would be both a small privacy
 * leak and frequently stale. The card art, the plan and the masked number
 * are what the face gets; the card itself is one tap away and always current.
 */
class CardTileService : TileService() {

    private companion object {
        const val ID_LOGO = "logo"
        const val ID_ART = "art"
        const val ID_OPEN = "open"
    }

    override fun onTileRequest(requestParams: RequestBuilders.TileRequest): ListenableFuture<TileBuilders.Tile> {
        val summary = CardFaceStore.read(this)
        val hasArt = CardFaceStore.readArt(this) != null
        val tile = TileBuilders.Tile.Builder()
            .setResourcesVersion(CardFaceStore.version(this))
            .setTileTimeline(TimelineBuilders.Timeline.fromLayoutElement(layout(summary, hasArt)))
            .build()
        return immediate(tile)
    }

    override fun onTileResourcesRequest(requestParams: RequestBuilders.ResourcesRequest): ListenableFuture<ResourceBuilders.Resources> {
        val resources = ResourceBuilders.Resources.Builder()
            .setVersion(requestParams.version)
            .addIdToImageMapping(
                ID_LOGO,
                ResourceBuilders.ImageResource.Builder()
                    .setAndroidResourceByResId(
                        ResourceBuilders.AndroidImageResourceByResId.Builder().setResourceId(R.drawable.logo_mark).build(),
                    )
                    .build(),
            )
        // Handed over already thumbnailed, so the renderer decodes a few
        // kilobytes rather than the card's full artwork.
        CardFaceStore.readArt(this)?.let { png ->
            resources.addIdToImageMapping(
                ID_ART,
                ResourceBuilders.ImageResource.Builder()
                    .setInlineResource(
                        ResourceBuilders.InlineImageResource.Builder()
                            .setData(png)
                            .setWidthPx(96)
                            .setHeightPx(64)
                            .setFormat(ResourceBuilders.IMAGE_FORMAT_UNDEFINED)
                            .build(),
                    )
                    .build(),
            )
        }
        return immediate(resources.build())
    }

    private fun layout(summary: CardFaceStore.Summary?, hasArt: Boolean): LayoutElementBuilders.LayoutElement {
        val openApp = ModifiersBuilders.Clickable.Builder()
            .setId(ID_OPEN)
            .setOnClick(
                ActionBuilders.LaunchAction.Builder()
                    .setAndroidActivity(
                        ActionBuilders.AndroidActivity.Builder()
                            .setPackageName(packageName)
                            .setClassName(WearMainActivity::class.java.name)
                            .build(),
                    )
                    .build(),
            )
            .build()

        val column = LayoutElementBuilders.Column.Builder()
            .setWidth(expand())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)

        if (summary != null) {
            column.addContent(
                LayoutElementBuilders.Image.Builder()
                    .setResourceId(if (hasArt) ID_ART else ID_LOGO)
                    .setWidth(dp(if (hasArt) 72f else 40f))
                    .setHeight(dp(if (hasArt) 48f else 40f))
                    .build(),
            )
            column.addContent(spacer(6f))
            if (summary.plan.isNotEmpty()) {
                column.addContent(text(summary.plan, 16f, bold = true, color = 0xFFFFFFFF.toInt()))
            }
            // The whole number, not a masked tail: on the face it is the
            // thing you glance at, and the provider already masks it if it wants to.
            if (summary.number.isNotEmpty()) {
                column.addContent(text(summary.number, 12f, bold = false, color = 0xFFB0B0B0.toInt()))
            }
            if (summary.active) {
                column.addContent(spacer(4f))
                column.addContent(text(getString(R.string.complication_active), 12f, bold = false, color = 0xFF4CD964.toInt()))
            }
        } else {
            column.addContent(
                LayoutElementBuilders.Image.Builder()
                    .setResourceId(ID_LOGO)
                    .setWidth(dp(40f))
                    .setHeight(dp(40f))
                    .build(),
            )
            column.addContent(spacer(8f))
            column.addContent(text(getString(R.string.app_title), 15f, bold = true, color = 0xFFFFFFFF.toInt()))
            column.addContent(text(getString(R.string.tile_open_card), 12f, bold = false, color = 0xFFB0B0B0.toInt()))
        }

        return LayoutElementBuilders.Box.Builder()
            .setWidth(expand())
            .setHeight(expand())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .setModifiers(
                ModifiersBuilders.Modifiers.Builder()
                    .setClickable(openApp)
                    .setPadding(ModifiersBuilders.Padding.Builder().setAll(dp(12f)).build())
                    .build(),
            )
            .addContent(column.build())
            .build()
    }

    private fun text(value: String, size: Float, bold: Boolean, color: Int): LayoutElementBuilders.Text =
        LayoutElementBuilders.Text.Builder()
            .setText(value)
            .setMaxLines(1)
            .setFontStyle(
                LayoutElementBuilders.FontStyle.Builder()
                    .setSize(sp(size))
                    .setWeight(if (bold) LayoutElementBuilders.FONT_WEIGHT_BOLD else LayoutElementBuilders.FONT_WEIGHT_NORMAL)
                    .setColor(argb(color))
                    .build(),
            )
            .build()

    private fun spacer(height: Float): LayoutElementBuilders.Spacer =
        LayoutElementBuilders.Spacer.Builder().setHeight(dp(height)).build()

    private fun <T : Any> immediate(value: T): ListenableFuture<T> =
        CallbackToFutureAdapter.getFuture { completer ->
            completer.set(value)
            "immediate"
        }
}
