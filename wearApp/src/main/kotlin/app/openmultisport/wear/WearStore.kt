package app.openmultisport.wear

import android.content.Context
import android.graphics.Bitmap
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.link.WatchImages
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
        val transferred: Boolean = false,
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

    // ── Independence ──────────────────────────────────────────────────

    fun readCredentials(): String? = readText("credentials.json")
    fun writeCredentials(json: String) = writeText("credentials.json", json)
    fun deleteCredentials() {
        file("credentials.json").delete()
        // And the session that came, or was made, with them.
        file("watch_session.json").delete()
    }

    /** The phone's session, where WatchFileStore looks for one. */
    fun writeSession(json: String) = writeText("watch_session.json", json)

    /** The provider region the phone was signed in to. Defaults to the first rather than failing outright. */
    fun readRegion(): String = readText("region.txt") ?: "cz"
    fun writeRegion(code: String) = writeText("region.txt", code)
    fun deleteRegion() = file("region.txt").delete()

    /**
     * The virtual-access device the card this watch holds is registered to.
     * Kept so an independent watch can notice the registration moving without
     * waiting for the phone to tell it. After a transfer this *is* the pair's
     * installation id: the phone gave it up and keeps only its fingerprint.
     */
    fun readCardDeviceId(): String? = readText("card_device.txt")
    fun writeCardDeviceId(id: String) = writeText("card_device.txt", id)
    fun deleteCardDeviceId() = file("card_device.txt").delete()

    /**
     * When the registration was last confirmed to be this watch's: by the
     * transfer itself, by the phone's attestation, or by this watch's own
     * refresh against the server. The 48-hour lease runs from here - see
     * `WatchLease` in the shared core.
     */
    fun readLastVerifiedAt(): Long? = readText("lease_verified_at.txt")?.toLongOrNull()

    /** The phone's developer mode, as last sent: the gate for the watch's own diagnostics. */
    fun readDeveloper(): Boolean = readText("developer.txt") == "1"
    fun writeDeveloper(on: Boolean) = writeText("developer.txt", if (on) "1" else "0")
    fun writeLastVerifiedAt(millis: Long) = writeText("lease_verified_at.txt", millis.toString())
    fun deleteLastVerifiedAt() = file("lease_verified_at.txt").delete()

    /**
     * True once a verification found the server pointing at some other
     * device than the id this watch holds. The watch learns it from its own
     * refresh or from the phone's fingerprint; either way the code is
     * withheld until the phone sorts the registration out.
     */
    fun readDrift(): Boolean = readText("lease_drift.txt") == "1"
    fun writeDrift(drifted: Boolean) = writeText("lease_drift.txt", if (drifted) "1" else "0")

    /**
     * The id on its way back to the phone after a reclaim.
     *
     * Moved here out of [readCardDeviceId] the moment the reclaim lands, so
     * this watch no longer holds a usable card while the answer is in flight
     * - and kept until a phone payload shows the card whole again, which is
     * the phone saying it has the id. A retained state item carries it until
     * then, so a process death on either side loses nothing.
     */
    fun readReturnOutbox(): String? = readText("return_outbox.txt")
    fun writeReturnOutbox(id: String) = writeText("return_outbox.txt", id)
    fun deleteReturnOutbox() = file("return_outbox.txt").delete()

    // ── Custody ───────────────────────────────────────────────────────

    /**
     * The stamp of the newest custody instruction applied. Anything older is
     * ignored, which is what makes this immune to delivery order.
     */
    fun readCustodyStamp(): Long = readText("custody_stamp.txt")?.toLongOrNull() ?: 0L
    fun writeCustodyStamp(millis: Long) = writeText("custody_stamp.txt", millis.toString())

    fun readFlags(): Flags {
        val state = readText("transfer_state.txt") ?: return Flags()
        return Flags(
            transferred = state.contains("transferred"),
            revoked = state.contains("revoked"),
            acknowledged = state.contains("acknowledged"),
            signedOut = state.contains("signedout"),
            cardElsewhere = state.contains("elsewhere"),
            notSetUp = state.contains("notsetup"),
        )
    }

    fun writeFlags(flags: Flags) {
        val parts = listOf(
            if (flags.transferred) "transferred" else "",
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

    // ── Identity ──────────────────────────────────────────────────────

    /**
     * Identifies this watch to the phone, so a card handed to one watch is not
     * silently picked up by another paired one. Stable per install - a
     * reinstall looks like a different watch, which is the safe direction to
     * be wrong in.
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
