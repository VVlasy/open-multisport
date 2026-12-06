package app.openmultisport.wear

import android.content.Context
import android.graphics.Bitmap
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.link.WatchImages
import com.google.android.gms.wearable.DataMap
import java.io.File
import java.util.UUID

/**
 * The watch's copy of everything, on disk.
 *
 * Written the moment a payload arrives so the card is on screen at the next
 * launch before the Data Layer has even connected. That is the difference
 * between a watch app that is useful at a turnstile and one that spins. The
 * files mirror `WatchConnectivityReceiver`'s on the Apple side one for one.
 */
class WearStore(context: Context) {

    private val dir: File = context.applicationContext.filesDir

    /** The custody the watch has been told, and what it has been told about it. */
    data class Flags(
        val revoked: Boolean = false,
        val acknowledged: Boolean = false,
        val signedOut: Boolean = false,
        val cardElsewhere: Boolean = false,
        val notSetUp: Boolean = false,
    )

    private fun file(name: String) = File(dir, name)

    // ── The card ──────────────────────────────────────────────────────

    fun readSnapshot(): CardSnapshot? =
        runCatching { readText("snapshot.json")?.let(SnapshotCodec::decode) }.getOrNull()

    fun readSnapshotText(): String? = readText("snapshot.json")

    fun writeSnapshot(json: String) = writeText("snapshot.json", json)

    fun deleteSnapshot() = file("snapshot.json").delete()

    /** The newest snapshot applied so far, by its own generation stamp. */
    fun lastAppliedGeneratedAt(): Long = readText("last_generated.txt")?.toLongOrNull() ?: 0L

    fun writeLastAppliedGeneratedAt(millis: Long) = writeText("last_generated.txt", millis.toString())

    // ── Left behind by 1.2 ────────────────────────────────────────────

    /**
     * 1.2 could hand the card to one watch along with the member's sign-in,
     * the region and the card's device id, so that watch could refresh on its
     * own. A mirror needs none of it, and the sign-in should not sit on a
     * watch that no longer uses it.
     */
    fun dropLegacyIndependence() {
        file("credentials.json").delete()
        file("region.txt").delete()
        file("card_device.txt").delete()
    }

    // ── Custody ───────────────────────────────────────────────────────

    /**
     * The stamp of the newest custody instruction applied. Anything older is
     * ignored, which is what makes this immune to delivery order.
     */
    fun readCustodyStamp(): Long = readText("custody_stamp.txt")?.toLongOrNull() ?: 0L
    fun writeCustodyStamp(millis: Long) = writeText("custody_stamp.txt", millis.toString())

    fun readFlags(): Flags {
        val state = readText("transfer_state.txt") ?: return Flags()
        // "transferred", written by 1.2, is ignored: every watch is a mirror.
        return Flags(
            revoked = state.contains("revoked"),
            acknowledged = state.contains("acknowledged"),
            signedOut = state.contains("signedout"),
            cardElsewhere = state.contains("elsewhere"),
            notSetUp = state.contains("notsetup"),
        )
    }

    fun writeFlags(flags: Flags) {
        val parts = listOf(
            if (flags.revoked) "revoked" else "",
            if (flags.acknowledged) "acknowledged" else "",
            if (flags.signedOut) "signedout" else "",
            if (flags.cardElsewhere) "elsewhere" else "",
            if (flags.notSetUp) "notsetup" else "",
        )
        writeText("transfer_state.txt", parts.joinToString("|"))
    }

    // ── Images ────────────────────────────────────────────────────────

    fun readAvatar(): Bitmap? = WatchImages.decode(readBytes("avatar.jpg"))
    fun writeAvatar(bytes: ByteArray) = writeBytes("avatar.jpg", bytes)
    fun deleteAvatar() = file("avatar.jpg").delete()

    fun readCardArt(): Bitmap? = WatchImages.decode(readBytes("cardart.jpg"))
    fun writeCardArt(bytes: ByteArray) = writeBytes("cardart.jpg", bytes)
    fun deleteCardArt() = file("cardart.jpg").delete()

    // ── The wallet ────────────────────────────────────────────────────

    /** The phone's last wallet item, as it came: see [WatchWallet]. */
    fun readWallet(): DataMap? =
        readBytes("wallet.bin")?.let { runCatching { DataMap.fromByteArray(it) }.getOrNull() }

    fun writeWallet(map: DataMap) = writeBytes("wallet.bin", map.toByteArray())

    // ── Identity ──────────────────────────────────────────────────────

    /**
     * Identifies this watch to the phone, which keeps one state item per
     * watch. Stable per install.
     */
    fun deviceId(): String {
        readText("device_id.txt")?.let { return it }
        val generated = UUID.randomUUID().toString().lowercase()
        writeText("device_id.txt", generated)
        return generated
    }

    // ── Plumbing ──────────────────────────────────────────────────────

    private fun readText(name: String): String? {
        val file = file(name)
        return runCatching { if (file.exists()) file.readText() else null }.getOrNull()
    }

    private fun writeText(name: String, value: String) {
        runCatching {
            val temp = file("$name.tmp")
            temp.writeText(value)
            temp.renameTo(file(name))
        }
    }

    private fun readBytes(name: String): ByteArray? {
        val file = file(name)
        return runCatching { if (file.exists()) file.readBytes() else null }.getOrNull()
    }

    private fun writeBytes(name: String, value: ByteArray) {
        runCatching {
            val temp = file("$name.tmp")
            temp.writeBytes(value)
            temp.renameTo(file(name))
        }
    }
}
