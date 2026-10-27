package app.openmultisport.wear

import android.content.Context
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.core.sync.WatchSync
import app.openmultisport.link.AppLanguage
import app.openmultisport.link.AppTheme
import app.openmultisport.link.Appearance
import app.openmultisport.link.Localization
import app.openmultisport.link.WearKeys
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.wearable.Asset
import com.google.android.gms.wearable.DataMap
import com.google.android.gms.wearable.Wearable
import kotlinx.coroutines.runBlocking
import java.util.concurrent.TimeUnit

/**
 * Applies a payload from the phone. The watch side of the custody contract.
 *
 * Custody is never worked out from what a message happens to contain - a
 * plain snapshot meaning the phone holds the card, a transfer key meaning the
 * watch does. That cannot survive reordering, and reordering is normal here:
 * the card item is a single retained slot the system hands over whenever the
 * watch next connects, so an item written *before* a hand-off can be seen
 * *after* a later one was. The phone states custody outright and stamps it,
 * and anything stale is dropped on the floor.
 */
class WatchReceiver(context: Context) {

    private val app = context.applicationContext
    private val store = WearStore(app)
    private val link = WatchLink(app)

    val deviceId: String get() = store.deviceId()

    /** One payload, live or retained, through the same door. */
    fun handle(map: DataMap) {
        adoptPreferences(map)
        // A preferences-only item carries neither custody nor a card, and
        // has nothing more to say.
        if (!map.containsKey(WatchSync.CUSTODY_KEY) && !map.containsKey(WatchSync.SNAPSHOT_KEY)) return

        // A hand-off addressed to another watch is not this watch's business,
        // snapshot included: applying its card would be exactly the duplicate
        // the pinning exists to prevent.
        val target = map.getString(WearKeys.TARGET_DEVICE)
        if (target != null && !target.equals(deviceId, ignoreCase = true) &&
            map.getString(WatchSync.TRANSFER_KEY) == CardLocation.WATCH.name
        ) {
            return
        }

        val custodyAccepted = applyCustody(map)

        // The snapshot half is guarded the way the custody half is. A snapshot
        // is trusted when its payload's custody was fresh (a transfer's own
        // card), or when this watch is a plain mirror, for which phone
        // snapshots are the entire point. A retained pre-transfer sync replayed
        // to an independent watch must not re-pin its device baseline.
        val flags = store.readFlags()
        val isMirror = !flags.transferred && !flags.revoked && !flags.signedOut
        if (!custodyAccepted && !isMirror) {
            WearState.changed()
            return
        }

        // The face rides with the card - and only as far as the card goes.
        val avatar = map.getAsset(WearKeys.AVATAR)?.let(::bytesOf)
        if (avatar != null && avatar.isNotEmpty()) store.writeAvatar(avatar)
        val art = map.getAsset(WearKeys.CARD_ART)?.let(::bytesOf)
        if (art != null && art.isNotEmpty()) store.writeCardArt(art)

        val text = map.getString(WatchSync.SNAPSHOT_KEY)
        if (text == null) {
            WearState.changed()
            return
        }
        val version = map.getInt(WatchSync.VERSION_KEY, WatchSync.PROTOCOL_VERSION)
        // A newer phone build: keep what we have rather than half-read it.
        if (version > WatchSync.PROTOCOL_VERSION) return
        val snapshot = SnapshotCodec.decode(text) ?: return

        // Mirror snapshots race: a retained replay and a fresh answer can land
        // in either order, and the older one arriving second used to overwrite
        // the newer. Custody-accepted payloads always apply; plain mirrors
        // apply only forward in generated time.
        if (!custodyAccepted && snapshot.generatedAtMillis < store.lastAppliedGeneratedAt()) return
        store.writeLastAppliedGeneratedAt(snapshot.generatedAtMillis)

        // A different card is a different face. Only the pieces this payload
        // did NOT just deliver are dropped; fresh ones above stay.
        val old = store.readSnapshot()
        if (old != null && old.card.id != snapshot.card.id) {
            if (avatar == null) store.deleteAvatar()
            if (art == null) store.deleteCardArt()
        }

        // The phone is the authority on which device the card is registered
        // to, so anything it sends re-baselines an independent watch's check.
        (snapshot.credential as? CheckInCredential.Multisport)
            ?.installationId?.let(store::writeCardDeviceId)

        store.writeSnapshot(text)
        WearState.changed()
        publishFace()
    }

    /**
     * Applies the custody instruction a payload carries, if it is newer than
     * the last one applied.
     * @return whether the payload's custody was fresh and applied.
     */
    private fun applyCustody(map: DataMap): Boolean {
        val custody = map.getString(WatchSync.CUSTODY_KEY) ?: return false
        val stamp = map.getLong(WatchSync.CUSTODY_AT_KEY, 0L)
        if (stamp <= store.readCustodyStamp()) return false

        // The stamp is written before the state, so a crash between the two
        // cannot come back with stamp zero and let an old instruction reapply.
        store.writeCustodyStamp(stamp)
        val current = store.readFlags()

        val next: WearStore.Flags = when (custody) {
            CardLocation.WATCH.name -> {
                map.getString(WatchSync.CREDENTIALS_KEY)?.takeIf { it.isNotEmpty() }?.let(store::writeCredentials)
                map.getString(WatchSync.REGION_KEY)?.takeIf { it.isNotEmpty() }?.let(store::writeRegion)
                WearStore.Flags(transferred = true)
            }
            WatchSync.SIGNED_OUT -> {
                // Everything goes. A revoke keeps the card so the watch can say
                // what happened to it; a sign-out has no account behind it, so
                // the face, the number and the code would all be claims about
                // somebody who is no longer signed in on the phone.
                store.deleteCredentials()
                store.deleteSnapshot()
                store.deleteRegion()
                store.deleteCardDeviceId()
                store.deleteAvatar()
                store.deleteCardArt()
                CardFaceStore.clear(app)
                WearStore.Flags(signedOut = true)
            }
            CardLocation.REVOKED.name -> {
                // A repeat revoke must not re-open a notice that has been read:
                // the phone re-sends one whenever a watch it does not recognise
                // speaks up, and the news has not changed.
                val acknowledged = current.revoked && current.acknowledged
                val reason = map.getString(WatchSync.REASON_KEY)
                // Credentials go - a revoked watch must not reach the API on its
                // own. The card itself stays, so the screen can explain itself.
                store.deleteCredentials()
                store.deleteRegion()
                store.deleteCardDeviceId()
                WearStore.Flags(
                    revoked = true,
                    acknowledged = acknowledged,
                    cardElsewhere = reason == WatchSync.REASON_CARD_ELSEWHERE,
                    notSetUp = reason == WatchSync.REASON_NOT_SET_UP,
                )
            }
            else -> {
                // PHONE - the card is a mirror again, and stays on disk.
                if (!current.transferred && !current.revoked && !current.signedOut) {
                    acknowledge(custody, stamp, current)
                    return true
                }
                store.deleteCredentials()
                WearStore.Flags()
            }
        }
        store.writeFlags(next)
        acknowledge(custody, stamp, next)
        WearState.changed()
        // The face on the watch face renders from the files this just rewrote,
        // and a custody change delivered in the background never passes
        // through the app-launch redraw.
        if (custody == WatchSync.SIGNED_OUT) CardFaceStore.clear(app) else CardFaceStore.requestSurfaceUpdates(app)
        return true
    }

    /**
     * Tells the phone this instruction landed. For a transfer this is the
     * moment the phone lets go of the card; for a reclaim, the moment its
     * sheet can say the watch stopped showing the code.
     */
    private fun acknowledge(custody: String, stamp: Long, flags: WearStore.Flags) {
        runBlocking {
            link.publishState(
                custody = custody,
                custodyAt = stamp,
                wantsSnapshot = !flags.transferred && !flags.signedOut && !flags.revoked,
            )
        }
    }

    /** The phone's language and look, adopted as this watch's own. Last in wins; nothing is stamped. */
    fun adoptPreferences(map: DataMap) {
        adoptLanguage(map)
        adoptTheme(map)
    }

    private fun adoptLanguage(map: DataMap) {
        val code = map.getString(WearKeys.LANGUAGE)?.takeIf { it.isNotEmpty() } ?: return
        if (AppLanguage.named(code) == null) return
        if (Localization.preference(app) == code) return
        Localization.setPreference(app, code)
        WearState.languageRevision.value = WearState.languageRevision.value + 1
    }

    private fun adoptTheme(map: DataMap) {
        val theme = AppTheme.named(map.getString(WearKeys.THEME)) ?: return
        if (Appearance.hasChoice(app) && Appearance.theme(app) == theme) return
        Appearance.setTheme(app, theme)
        WearState.themeRevision.value = WearState.themeRevision.value + 1
    }

    /** Hands the watch face its glanceable summary from what is on disk now. */
    fun publishFace() {
        val flags = store.readFlags()
        val snapshot = store.readSnapshot()
        if (flags.signedOut || snapshot == null) {
            CardFaceStore.clear(app)
            return
        }
        CardFaceStore.write(
            app,
            CardFaceStore.Summary(
                hasCard = true,
                number = snapshot.card.displayNumber ?: "",
                plan = snapshot.card.planName ?: "",
                active = snapshot.card.status == CardStatus.ACTIVE,
            ),
            art = store.readCardArt(),
        )
    }

    /** Reads an asset's bytes. Blocking, on purpose: the caller is a background service thread. */
    private fun bytesOf(asset: Asset): ByteArray? = runCatching {
        val response = Tasks.await(Wearable.getDataClient(app).getFdForAsset(asset), 10, TimeUnit.SECONDS)
        response.inputStream.use { it.readBytes() }
    }.getOrNull()
}
