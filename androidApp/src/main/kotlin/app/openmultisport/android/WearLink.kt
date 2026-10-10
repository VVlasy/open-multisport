package app.openmultisport.android

import android.content.Context
import android.net.Uri
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.DeviceBindingChange
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.core.sync.WatchSync
import app.openmultisport.link.Localization
import app.openmultisport.link.WatchImages
import app.openmultisport.link.WearKeys
import com.google.android.gms.wearable.Asset
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.CapabilityInfo
import com.google.android.gms.wearable.DataClient
import com.google.android.gms.wearable.DataMap
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.Node
import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await

/**
 * Phone side of the phone-to-watch link, over the Wearable Data Layer.
 *
 * Everything here has to work with no UI on screen. The Data Layer launches
 * the app in the background to deliver a watch's message, and that launch
 * builds no Activity - so this is a process singleton, reached from the
 * listener service and the background worker as well as from the view model,
 * and it loads through `CoreEnvironment.client` rather than a view model that
 * may not exist.
 *
 * Which transport does what:
 *   - one **data item** at `WearKeys.CARD_PATH` - the latest snapshot and the
 *     latest custody instruction, replacing whatever was there. Delivered
 *     whenever the watch next connects; neither app has to be open. Every
 *     custody instruction is stamped, and the watch ignores a stale one, so
 *     the item being a single retained slot is safe.
 *   - one data item **per watch** at `WearKeys.WATCH_STATE_PATH_PREFIX` - the
 *     watch's own check-in, its acknowledgement of a hand-off, and its queued
 *     snapshot request. Guaranteed the same way, in the other direction.
 *   - **messages** - the live fast path for a snapshot request while both are
 *     connected. Never the only route to anything.
 */
class WearLink private constructor(context: Context) {

    companion object {
        @Volatile
        private var instance: WearLink? = null

        fun get(context: Context): WearLink =
            instance ?: synchronized(this) {
                instance ?: WearLink(context.applicationContext).also { instance = it }
            }

        private const val PREFS = "open_multisport_wear"
        private const val KEY_LAST_WATCH = "lastWatchDeviceId"
        private const val KEY_PENDING_TRANSFER_STAMP = "pendingTransferStamp"
        private const val KEY_PENDING_TRANSFER_DEVICE = "pendingTransferDevice"
        private const val KEY_PENDING_RECLAIM_STAMP = "pendingReclaimStamp"
        private const val KEY_LAST_SYNCED = "lastSyncedAt"
    }

    private val app = context.applicationContext
    private val dataClient = Wearable.getDataClient(app)
    private val capabilityClient = Wearable.getCapabilityClient(app)
    private val nodeClient = Wearable.getNodeClient(app)
    private val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val client: OpenMultisportClient get() = CoreEnvironment.client(app)

    /**
     * False until the first capability query has answered. Before that "no
     * watch paired" and "watch paired" are indistinguishable, and nothing may
     * draw a conclusion from the flags below.
     */
    private val _hasActivatedSession = MutableStateFlow(false)
    val hasActivatedSession: StateFlow<Boolean> = _hasActivatedSession.asStateFlow()

    private val _isWatchPaired = MutableStateFlow(false)
    val isWatchPaired: StateFlow<Boolean> = _isWatchPaired.asStateFlow()

    private val _isWatchAppInstalled = MutableStateFlow(false)
    val isWatchAppInstalled: StateFlow<Boolean> = _isWatchAppInstalled.asStateFlow()

    /** A watch with the app, connected right now. */
    private val _isWatchReachable = MutableStateFlow(false)
    val isWatchReachable: StateFlow<Boolean> = _isWatchReachable.asStateFlow()

    /** The last watch to identify itself, so a transfer can be pinned to it. */
    private val _lastWatchDeviceId = MutableStateFlow(prefs.getString(KEY_LAST_WATCH, null))
    val lastWatchDeviceId: StateFlow<String?> = _lastWatchDeviceId.asStateFlow()

    /**
     * True while a hand-off is sent but not yet acknowledged. Custody only
     * moves to the watch once this clears: flipping on send would stop the
     * phone showing the code while the watch might never have received it,
     * leaving the card on neither device.
     */
    private val _isTransferPending = MutableStateFlow(prefs.contains(KEY_PENDING_TRANSFER_STAMP))
    val isTransferPending: StateFlow<Boolean> = _isTransferPending.asStateFlow()

    private val _isReclaimPending = MutableStateFlow(prefs.contains(KEY_PENDING_RECLAIM_STAMP))
    val isReclaimPending: StateFlow<Boolean> = _isReclaimPending.asStateFlow()

    private val _lastSyncedAt = MutableStateFlow(prefs.getLong(KEY_LAST_SYNCED, 0L).takeIf { it > 0 })
    val lastSyncedAt: StateFlow<Long?> = _lastSyncedAt.asStateFlow()

    private val _lastWatchContactAt = MutableStateFlow(client.watchLastContactMillis)
    val lastWatchContactAt: StateFlow<Long?> = _lastWatchContactAt.asStateFlow()

    /** Bumped whenever custody changes from a background path, so the UI re-reads it. */
    private val _custodyRevision = MutableStateFlow(0)
    val custodyRevision: StateFlow<Int> = _custodyRevision.asStateFlow()

    /** Snapshots loaded on the watch's behalf, so a screen that is up can show them too. */
    private val _snapshotEvents = MutableSharedFlow<CardSnapshot>(extraBufferCapacity = 4)
    val snapshotEvents: SharedFlow<CardSnapshot> = _snapshotEvents.asSharedFlow()

    private var activated = false
    private var isFetchingImage = false
    private var signOutAnnounced = false

    /**
     * The watch most recently heard from, holder or not. Distinct from
     * [lastWatchDeviceId], which only ever holds an *admitted* watch and is
     * what transfers are addressed to.
     */
    private var lastSpeakingWatchDeviceId: String? = null

    private val capabilityListener = CapabilityClient.OnCapabilityChangedListener { onCapabilityChanged(it) }

    /** Safe to call more than once; only the first call does anything. */
    fun activate() {
        if (activated) return
        activated = true
        runCatching { capabilityClient.addListener(capabilityListener, WearKeys.WEAR_CAPABILITY) }
        scope.launch {
            refreshWatchFacts()
            settleFromRetainedWatchState()
        }
    }

    /**
     * Finishes a hand-off the watch acknowledged while nothing here was
     * listening. The watch's state item is retained by the system, so the
     * acknowledgement is still there to be read at the next launch - which is
     * what keeps "watch may have the card, phone still says PHONE" from
     * outliving a process death.
     */
    private suspend fun settleFromRetainedWatchState() {
        val uri = Uri.Builder().scheme(PutDataRequest.WEAR_URI_SCHEME).authority("*").path(WearKeys.WATCH_STATE_PATH_PREFIX).build()
        val buffer = runCatching { dataClient.getDataItems(uri, DataClient.FILTER_PREFIX).await() }.getOrNull() ?: return
        try {
            for (item in buffer) {
                val map = DataMapItem.fromDataItem(item.freeze()).dataMap
                val device = map.getString(WearKeys.DEVICE) ?: continue
                if (client.isForeignWatch(device)) continue
                settlePendingHandoffs(map.getString(WatchSync.CUSTODY_KEY), map.getLong(WatchSync.CUSTODY_AT_KEY, 0L), device)
            }
        } finally {
            buffer.release()
        }
    }

    suspend fun refreshWatchFacts() {
        val info = runCatching {
            capabilityClient.getCapability(WearKeys.WEAR_CAPABILITY, CapabilityClient.FILTER_ALL).await()
        }.getOrNull()
        val connected = runCatching { nodeClient.connectedNodes.await() }.getOrDefault(emptyList())
        applyWatchFacts(info?.nodes ?: emptySet(), connected)
    }

    fun onCapabilityChanged(info: CapabilityInfo) {
        scope.launch {
            val connected = runCatching { nodeClient.connectedNodes.await() }.getOrDefault(emptyList())
            applyWatchFacts(info.nodes, connected)
        }
    }

    private fun applyWatchFacts(appNodes: Set<Node>, connected: List<Node>) {
        _isWatchAppInstalled.value = appNodes.isNotEmpty()
        _isWatchPaired.value = appNodes.isNotEmpty() || connected.isNotEmpty()
        _isWatchReachable.value = appNodes.any { it.isNearby }
        _hasActivatedSession.value = true
    }

    // ── Sending ───────────────────────────────────────────────────────

    /**
     * What every fresh snapshot goes through, from whichever path produced it.
     *
     * The device-binding check comes first, and it is not a refresh problem.
     * The phone and the watch share one virtual-access registration, so when
     * the card is activated on another device they are both the old device -
     * and the right answer for both is to stop, not to sync harder.
     * @return false when the snapshot must not reach the wrist at all.
     */
    fun reconcile(snapshot: CardSnapshot): Boolean {
        val change = client.reconcileDeviceBinding(snapshot)
        if (change == DeviceBindingChange.SUPERSEDED || client.cardNeedsSetup(snapshot)) {
            // Only a watch that is actually holding the card can have it taken
            // away. Recording REVOKED when custody is already on the phone
            // invents a hand-off that never happened.
            if (client.cardLocation == CardLocation.WATCH) {
                client.revokeFromWatch()
                custodyChanged()
            }
            // Two different facts arrive here: activated on some other device,
            // or registered nowhere - which is where the phone sits for the
            // length of the setup wizard.
            sendRevoke(
                if (change == DeviceBindingChange.SUPERSEDED) WatchSync.REASON_CARD_ELSEWHERE
                else WatchSync.REASON_NOT_SET_UP,
            )
            return false
        }
        if (client.cardLocation == CardLocation.WATCH) {
            // The card is the watch's, so no card goes out - but the phone
            // has just confirmed with the server that the registration is
            // still the pair's, and that is what the watch's 48-hour lease
            // runs on. Only the fingerprint travels.
            sendAttest()
            return false
        }
        if (client.cardLocation != CardLocation.PHONE) return false
        // And not while a hand-off is in flight: the retained item must not be
        // rewritten between sending the transfer and the watch confirming it.
        if (_isTransferPending.value) return false
        send(snapshot)
        return true
    }

    /** Pushes the snapshot to the watch (regular sync, no transfer). */
    fun send(snapshot: CardSnapshot) {
        scope.launch { push(snapshot) }
    }

    private suspend fun push(snapshot: CardSnapshot) {
        signOutAnnounced = false
        val client = client
        putItem(WearKeys.CARD_PATH) {
            putInt(WatchSync.VERSION_KEY, WatchSync.PROTOCOL_VERSION)
            putString(WatchSync.SNAPSHOT_KEY, SnapshotCodec.encode(snapshot))
            // Says outright where the card is, rather than leaving the watch to
            // infer it from what this payload happens to contain. Stamped with
            // the *stored* stamp: syncs are state, instructions are news.
            putString(WatchSync.CUSTODY_KEY, client.cardLocation.name)
            putLong(WatchSync.CUSTODY_AT_KEY, client.custodyChangedAtMillis)
            putString(WatchSync.REGION_KEY, CoreEnvironment.region(app) ?: "cz")
            common()
            images(snapshot)
        }
        markSynced()
    }

    /** Transfers the card to the watch with credentials for independent auth. */
    fun sendTransfer(snapshot: CardSnapshot, credentialsJson: String, sessionJson: String?) {
        val stamp = freshStamp()
        val target = _lastWatchDeviceId.value
        // Written down before it is sent: a process that dies between send and
        // acknowledgement must still be able to finish the sentence.
        prefs.edit()
            .putLong(KEY_PENDING_TRANSFER_STAMP, stamp)
            .putString(KEY_PENDING_TRANSFER_DEVICE, target ?: "")
            .apply()
        _isTransferPending.value = true
        scope.launch {
            putItem(WearKeys.CARD_PATH) {
                fill(WatchSync.encodeTransfer(snapshot, credentialsJson, CoreEnvironment.region(app) ?: "cz", stamp))
                // The session too, not only the credentials: see WearKeys.WATCH_SESSION.
                sessionJson?.let { putString(WearKeys.WATCH_SESSION, it) }
                target?.let { putString(WearKeys.TARGET_DEVICE, it) }
                common()
                images(snapshot)
            }
            markSynced()
        }
    }

    /**
     * Vouches for a watch that holds the card: the fingerprint of the id the
     * server reports, and when the phone last asked. Carries the *stored*
     * custody stamp on purpose - this is not a custody instruction, and the
     * watch's stamp guard must see nothing newer. It rides the card item,
     * which the watch no longer needs for the card itself: custody moved only
     * after the watch acknowledged the transfer.
     */
    fun sendAttest() {
        val attestation = client.attestation() ?: return
        scope.launch {
            putItem(WearKeys.CARD_PATH) {
                fill(WatchSync.encodeAttest(attestation.fingerprint, attestation.verifiedAtMillis, client.custodyChangedAtMillis))
                common()
            }
        }
    }

    /**
     * Tells the watch the card has come back to the phone. The watch keeps it
     * and goes back to being a mirror. [stamp] is the custody stamp the phone
     * has just written, so the plain syncs that follow carry the same one and
     * the watch's acknowledgement matches either.
     *
     * The id comes back in the acknowledgement - see [handleWatchState] -
     * and until it does the phone draws no code.
     */
    /**
     * The member closed the sheet before the watch took the card. The item
     * may already be on the watch, so a reclaim stamped now follows it:
     * applied before the hand-off, the hand-off is then too old to apply;
     * applied after, the watch lets go again and hands the id back.
     */
    fun cancelTransfer() {
        prefs.edit().remove(KEY_PENDING_TRANSFER_STAMP).remove(KEY_PENDING_TRANSFER_DEVICE).apply()
        _isTransferPending.value = false
        sendReclaim(System.currentTimeMillis())
    }

    /**
     * The return called off before the watch answered. The data item still
     * carries it, so a watch that wakes may take it anyway and hand the id
     * back - and custody then follows the id.
     */
    fun cancelReclaim() {
        prefs.edit().remove(KEY_PENDING_RECLAIM_STAMP).apply()
        _isReclaimPending.value = false
    }

    fun sendReclaim(stamp: Long) {
        prefs.edit()
            .putLong(KEY_PENDING_RECLAIM_STAMP, stamp)
            .remove(KEY_PENDING_TRANSFER_STAMP)
            .remove(KEY_PENDING_TRANSFER_DEVICE)
            .apply()
        _isTransferPending.value = false
        _isReclaimPending.value = true
        scope.launch {
            putItem(WearKeys.CARD_PATH) {
                fill(WatchSync.encodeReclaim(stamp))
                common()
            }
        }
    }

    /**
     * @param reason what the watch should say about it - "moved to another
     * device" and "taken back" are not the same sentence.
     * @param targetDevice a single watch to address, on its own path, so the
     * holder's item is left alone. Null broadcasts on the card item.
     */
    fun sendRevoke(reason: String, stamp: Long = freshStamp(), targetDevice: String? = null) {
        val path = if (targetDevice != null) WearKeys.REVOKE_PATH_PREFIX + targetDevice else WearKeys.CARD_PATH
        // With the fingerprint of whatever the server names now, so a watch
        // cut off for "card elsewhere" can see for itself that the id it
        // holds is no longer the registered one.
        val fingerprint = client.serverFingerprint
        scope.launch {
            putItem(path) {
                fill(WatchSync.encodeRevoke(stamp, reason, fingerprint))
                common()
            }
        }
    }

    /**
     * Tells the watch the account is gone, so it keeps nothing.
     *
     * Not a revoke: that leaves the card on screen so the watch can explain
     * why it is dark, which is right when the card was taken away and wrong
     * when there is no longer an account for it to belong to.
     */
    fun sendSignOut() {
        // The connection facts describe this account's watch; they go with it.
        forgetPersistedFacts()
        val stamp = freshStamp()
        scope.launch {
            putItem(WearKeys.CARD_PATH) {
                fill(WatchSync.encodeSignOut(stamp))
                common()
            }
        }
    }

    /**
     * The stamp to put on a custody *instruction*: now. A transfer waits for
     * the watch to confirm before the phone writes anything, so the stored
     * stamp still describes the previous change and the instruction would
     * fail the watch's `newer than what I have` test and vanish.
     */
    private fun freshStamp(): Long = System.currentTimeMillis()

    private suspend fun putItem(path: String, build: DataMap.() -> Unit) {
        val request = PutDataMapRequest.create(path).apply { dataMap.build() }
            .asPutDataRequest()
            .setUrgent()
        runCatching { dataClient.putDataItem(request).await() }
            .onFailure { println("[watch-sync] putDataItem failed: $it") }
    }

    private fun DataMap.common() {
        // The Data Layer drops a byte-identical item, and a revoke carries no
        // timestamp of its own; the wall clock is what makes every put new.
        putLong(WearKeys.SYNCED_AT, System.currentTimeMillis())
        // The wrist mirrors the phone's language, not the watch's system one.
        putString(WearKeys.LANGUAGE, Localization.effective(app).code)
        // And the phone's developer mode, the gate for the watch's own diagnostics.
        putBoolean(WearKeys.DEVELOPER, CoreEnvironment.developerMode(app))
    }

    private fun DataMap.fill(payload: Map<String, Any>) {
        for ((key, value) in payload) {
            when (value) {
                is Int -> putInt(key, value)
                is Long -> putLong(key, value)
                is String -> putString(key, value)
                is Boolean -> putBoolean(key, value)
                else -> putString(key, value.toString())
            }
        }
    }

    /**
     * The photo and the artwork to put on the wrist, when the phone has them.
     *
     * The download happens once and off the sync path - this never blocks on
     * the network - and the push that follows it carries the result. The
     * completion goes back through [reconcile], never straight to [send]: it
     * can land after a transfer commits, and an unguarded send would then
     * rewrite the retained item under a hand-off.
     */
    private fun DataMap.images(snapshot: CardSnapshot) {
        avatarBytes(snapshot)?.let { putAsset(WearKeys.AVATAR, Asset.createFromBytes(it)) }
        cardArtBytes(snapshot)?.let { putAsset(WearKeys.CARD_ART, Asset.createFromBytes(it)) }
    }

    private fun avatarBytes(snapshot: CardSnapshot): ByteArray? {
        val account = snapshot.member?.id ?: snapshot.card.id
        AvatarStore.load(app, client.providerId, account)?.let { return WatchImages.encode(it) }
        val url = snapshot.card.photoUrl ?: return null
        RemoteImageCache.load(app, url)?.let { return WatchImages.encode(it) }
        fetchImage(url, snapshot)
        return null
    }

    private fun cardArtBytes(snapshot: CardSnapshot): ByteArray? {
        val url = snapshot.card.imageUrl ?: return null
        RemoteImageCache.load(app, url)?.let { return WatchImages.encode(it) }
        fetchImage(url, snapshot)
        return null
    }

    private fun fetchImage(url: String, snapshot: CardSnapshot) {
        synchronized(this) {
            if (isFetchingImage) return
            isFetchingImage = true
        }
        scope.launch {
            try {
                RemoteImageCache.fetch(app, url) ?: return@launch
                reconcile(snapshot)
            } finally {
                synchronized(this@WearLink) { isFetchingImage = false }
            }
        }
    }

    private fun markSynced() {
        val now = System.currentTimeMillis()
        prefs.edit().putLong(KEY_LAST_SYNCED, now).apply()
        _lastSyncedAt.value = now
    }

    // ── Receiving ─────────────────────────────────────────────────────

    /**
     * Vets an inbound watch and records the contact. False means ignore it.
     *
     * A phone can be paired with more than one watch, and a data item reaches
     * all of them. So the holder is pinned at transfer time, and any *other*
     * watch that speaks up while the card is out has its copy revoked - on a
     * path addressed to it alone - rather than being served. Otherwise
     * switching watches would hand the card over silently and leave two of
     * them believing they hold it.
     */
    fun admit(deviceId: String?): Boolean {
        if (deviceId != null && client.isForeignWatch(deviceId)) {
            println("[watch-sync] a second watch spoke up; revoking its copy")
            // Remembered before it is refused: the contact gate asks who is
            // speaking, and a foreign watch that was never written down looked
            // exactly like the holder.
            lastSpeakingWatchDeviceId = deviceId
            sendRevoke(WatchSync.REASON_WITHDRAWN, targetDevice = deviceId)
            return false
        }
        if (deviceId != null) {
            client.recordWatchDeviceId(deviceId)
            lastSpeakingWatchDeviceId = deviceId
            _lastWatchDeviceId.value = deviceId
            prefs.edit().putString(KEY_LAST_WATCH, deviceId).apply()
        }
        noteContact()
        return true
    }

    /** The watch's own state item: check-in, hand-off acknowledgement, request, returned id. */
    fun handleWatchState(map: DataMap) {
        val device = map.getString(WearKeys.DEVICE)
        if (!admit(device)) return
        settlePendingHandoffs(map.getString(WatchSync.CUSTODY_KEY), map.getLong(WatchSync.CUSTODY_AT_KEY, 0L), device)
        map.getString(WatchSync.RETURNED_ID_KEY)?.takeIf { it.isNotBlank() }?.let { acceptReturnedId(it) }
        if (map.getBoolean(WearKeys.WANTS_SNAPSHOT, false)) serveSnapshotRequest()
    }

    /**
     * The id coming home. Accepted only when it hashes to the fingerprint the
     * phone kept; then the cached card draws a code again at once, and a
     * plain sync goes out so the watch sees custody PHONE with the card whole
     * - its cue to drop the copy it was holding for the answer.
     */
    private fun acceptReturnedId(installationId: String) {
        val accepted = client.acceptReturnedInstallationId(installationId)
        if (!accepted) {
            println("[watch-sync] the watch returned an id that is not this phone's; ignoring")
            return
        }
        // Custody follows the id: a return called off, then answered by the
        // watch after all, still ends with the card here.
        if (client.cardLocation == CardLocation.WATCH) client.reclaimToPhone()
        custodyChanged()
        client.cachedSnapshot()?.let { snapshot ->
            _snapshotEvents.tryEmit(snapshot)
            reconcile(snapshot)
        }
    }

    /**
     * Commits a hand-off the watch has confirmed. The watch reports the
     * newest custody stamp it applied; a report at or past the pending one,
     * with the matching custody, is the acknowledgement.
     */
    private fun settlePendingHandoffs(custody: String?, applied: Long, device: String?) {
        val pendingTransfer = prefs.getLong(KEY_PENDING_TRANSFER_STAMP, 0L)
        if (pendingTransfer > 0 && custody == CardLocation.WATCH.name && applied >= pendingTransfer) {
            val target = prefs.getString(KEY_PENDING_TRANSFER_DEVICE, null)?.takeIf { it.isNotEmpty() } ?: device
            // The watch has it. Only now does the phone let go.
            if (client.cardLocation == CardLocation.PHONE) client.transferToWatch(target)
            prefs.edit().remove(KEY_PENDING_TRANSFER_STAMP).remove(KEY_PENDING_TRANSFER_DEVICE).apply()
            _isTransferPending.value = false
            custodyChanged()
        }
        val pendingReclaim = prefs.getLong(KEY_PENDING_RECLAIM_STAMP, 0L)
        if (pendingReclaim > 0 && custody == CardLocation.PHONE.name && applied >= pendingReclaim) {
            prefs.edit().remove(KEY_PENDING_RECLAIM_STAMP).apply()
            _isReclaimPending.value = false
        }
    }

    /** The whole background round trip: the watch asked, we load, we push. */
    fun serveSnapshotRequest() {
        scope.launch {
            // Answered before anything is loaded: with nobody signed in there
            // is no snapshot to send, and a watch that missed the sign-out
            // would otherwise show yesterday's code for ever.
            if (!client.isSignedIn) {
                if (!signOutAnnounced) {
                    signOutAnnounced = true
                    sendSignOut()
                }
                return@launch
            }
            val snapshot = loadSnapshot(forceRefresh = true) ?: return@launch
            reconcile(snapshot)
        }
    }

    /**
     * Loads a snapshot with no UI involved, and tells any screen that is up
     * about it through [snapshotEvents]. A stale card beats no card: the
     * watch can still derive a code from it.
     */
    suspend fun loadSnapshot(forceRefresh: Boolean): CardSnapshot? {
        val client = client
        if (!client.isSignedIn) return client.cachedSnapshot()
        val result = if (forceRefresh) client.reloadSnapshot() else client.loadSnapshot(5 * 60_000)
        result.snapshot?.let { _snapshotEvents.tryEmit(it) }
        return result.snapshot ?: client.cachedSnapshot()
    }

    /**
     * Whether contact evidence may be credited to the card's holder. While
     * the card is on watch A, a wearer using watch B must not keep refreshing
     * the stamp the 48-hour revoke window for the missing holder depends on.
     */
    private val contactCountsForHolder: Boolean
        get() {
            if (client.cardLocation != CardLocation.WATCH) return true
            val speaking = lastSpeakingWatchDeviceId ?: return true
            return !client.isForeignWatch(speaking)
        }

    private fun noteContact() {
        if (!contactCountsForHolder) return
        client.recordWatchContact()
        _lastWatchContactAt.value = client.watchLastContactMillis
    }

    /** Forgets them. The facts describe an account's watch relationship, so they go when the account does. */
    fun forgetPersistedFacts() {
        prefs.edit()
            .remove(KEY_LAST_SYNCED)
            .remove(KEY_PENDING_TRANSFER_STAMP)
            .remove(KEY_PENDING_TRANSFER_DEVICE)
            .remove(KEY_PENDING_RECLAIM_STAMP)
            .apply()
        _lastSyncedAt.value = null
        _lastWatchContactAt.value = null
        _isTransferPending.value = false
        _isReclaimPending.value = false
    }

    fun custodyChanged() {
        _custodyRevision.value = _custodyRevision.value + 1
    }
}
