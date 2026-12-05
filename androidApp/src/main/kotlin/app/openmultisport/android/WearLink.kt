package app.openmultisport.android

import android.content.Context
import app.openmultisport.android.cards.CardTypes
import app.openmultisport.android.cards.DefaultCard
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.DeviceBindingChange
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.core.sync.WatchSync
import app.openmultisport.link.Appearance
import app.openmultisport.link.Localization
import app.openmultisport.link.WatchImages
import app.openmultisport.link.WearKeys
import com.google.android.gms.wearable.Asset
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.CapabilityInfo
import com.google.android.gms.wearable.DataMap
import com.google.android.gms.wearable.Node
import com.google.android.gms.wearable.PutDataMapRequest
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
 *     latest custody instruction (card here, card elsewhere, signed out),
 *     replacing whatever was there. Every watch mirrors it; the card never
 *     leaves the phone. Delivered
 *     whenever the watch next connects; neither app has to be open. Every
 *     custody instruction is stamped, and the watch ignores a stale one, so
 *     the item being a single retained slot is safe.
 *   - one data item **per watch** at `WearKeys.WATCH_STATE_PATH_PREFIX` - the
 *     watch's own check-in and its queued snapshot request. Guaranteed the same way, in the other direction.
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
        // Written by 1.2, which could hand the card to one watch. Cleared on
        // first launch; nothing reads them.
        private val LEGACY_KEYS = listOf(
            "lastWatchDeviceId", "pendingTransferStamp", "pendingTransferDevice", "pendingReclaimStamp",
        )
        private const val KEY_LAST_SYNCED = "lastSyncedAt"
    }

    private val app = context.applicationContext
    private val dataClient = Wearable.getDataClient(app)
    private val capabilityClient = Wearable.getCapabilityClient(app)
    private val nodeClient = Wearable.getNodeClient(app)
    private val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val client: OpenMultisportClient get() = CoreEnvironment.client(app)

    /** Garmin watches get the same three messages as the Wear OS watch, over their own link. */
    private val garmin: GarminLink get() = GarminLink.get(app)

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

    private val _lastSyncedAt = MutableStateFlow(prefs.getLong(KEY_LAST_SYNCED, 0L).takeIf { it > 0 })
    val lastSyncedAt: StateFlow<Long?> = _lastSyncedAt.asStateFlow()

    private val _lastWatchContactAt = MutableStateFlow(client.watchLastContactMillis)
    val lastWatchContactAt: StateFlow<Long?> = _lastWatchContactAt.asStateFlow()

    /** Snapshots loaded on the watch's behalf, so a screen that is up can show them too. */
    private val _snapshotEvents = MutableSharedFlow<CardSnapshot>(extraBufferCapacity = 4)
    val snapshotEvents: SharedFlow<CardSnapshot> = _snapshotEvents.asSharedFlow()

    private var activated = false
    private var isFetchingImage = false
    private var signOutAnnounced = false

    private val capabilityListener = CapabilityClient.OnCapabilityChangedListener { onCapabilityChanged(it) }

    /** Safe to call more than once; only the first call does anything. */
    fun activate() {
        if (activated) return
        activated = true
        prefs.edit().apply { LEGACY_KEYS.forEach(::remove) }.apply()
        runCatching { capabilityClient.addListener(capabilityListener, WearKeys.WEAR_CAPABILITY) }
        scope.launch { refreshWatchFacts() }
        sendWallet()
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
            // Two different facts arrive here: activated on some other device,
            // or registered nowhere - which is where the phone sits for the
            // length of the setup wizard.
            sendRevoke(
                if (change == DeviceBindingChange.SUPERSEDED) WatchSync.REASON_CARD_ELSEWHERE
                else WatchSync.REASON_NOT_SET_UP,
            )
            return false
        }
        send(snapshot)
        return true
    }

    /** Pushes the snapshot to every watch, Garmins included. */
    fun send(snapshot: CardSnapshot) {
        scope.launch { push(snapshot) }
        garmin.sendSync(snapshot)
    }

    private suspend fun push(snapshot: CardSnapshot) {
        signOutAnnounced = false
        val client = client
        putItem(WearKeys.CARD_PATH) {
            putInt(WatchSync.VERSION_KEY, WatchSync.PROTOCOL_VERSION)
            putString(WatchSync.SNAPSHOT_KEY, SnapshotCodec.encode(snapshot))
            // Says outright that the card is usable, rather than leaving the
            // watch to infer it from what this payload happens to contain.
            // Stamped with the *stored* stamp: syncs are state, instructions
            // are news.
            putString(WatchSync.CUSTODY_KEY, CardLocation.PHONE.name)
            putLong(WatchSync.CUSTODY_AT_KEY, client.custodyChangedAtMillis)
            common()
            images(snapshot)
        }
        markSynced()
    }

    /**
     * Tells every watch the card is not usable here: activated on another
     * device, or not set up anywhere yet.
     * @param reason which of the two, so the watch says the same as the phone.
     */
    fun sendRevoke(reason: String, stamp: Long = freshStamp()) {
        garmin.sendRevoke(reason, stamp)
        scope.launch {
            putItem(WearKeys.CARD_PATH) {
                fill(WatchSync.encodeRevoke(stamp, reason))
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
        garmin.sendSignOut(stamp)
        scope.launch {
            putItem(WearKeys.CARD_PATH) {
                fill(WatchSync.encodeSignOut(stamp))
                common()
            }
        }
    }

    /**
     * The stamp to put on a custody *instruction*: now, so it passes the
     * watch's `newer than what I have` test. Plain syncs carry the stored one.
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
        // And the phone's look, for the same reason.
        putString(WearKeys.THEME, Appearance.theme(app).code)
    }

    /**
     * Tells the watch the language and the look, right now, whatever custody
     * says. The card item carries both as well, but is only rewritten when a
     * snapshot may go to the wrist; this one may always go.
     */
    fun sendPreferences() {
        scope.launch { putItem(WearKeys.PREFERENCES_PATH) { common() } }
    }

    /**
     * Tells the watch the whole wallet: the person's own cards, the default
     * card and the account card's type. Called whenever any of it changes,
     * and once per launch - the item is retained, so a watch that is away
     * gets it when it is next in range.
     */
    fun sendWallet() {
        val cards = CoreEnvironment.localCards(app).list()
        val defaultCard = DefaultCard.stored(app) ?: ""
        val account = CardTypes.account(CoreEnvironment.providerChoice(app)).id
        scope.launch {
            putItem(WearKeys.WALLET_PATH) {
                putLong(WearKeys.SYNCED_AT, System.currentTimeMillis())
                putDataMapArrayList(
                    WearKeys.WALLET_CARDS,
                    ArrayList(
                        cards.map { card ->
                            DataMap().apply {
                                putString(WearKeys.CARD_ID, card.id)
                                putString(WearKeys.CARD_NAME, card.name)
                                putString(WearKeys.CARD_PAYLOAD, card.payload)
                                putString(WearKeys.CARD_SYMBOLOGY, card.symbology.name)
                                putString(WearKeys.CARD_NOTE, card.note)
                                putString(WearKeys.CARD_COLOR, card.colorHex)
                            }
                        },
                    ),
                )
                putString(WearKeys.WALLET_DEFAULT, defaultCard)
                putString(WearKeys.WALLET_ACCOUNT, account)
            }
        }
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
     * completion goes back through [reconcile], never straight to [send], so
     * a card that moved elsewhere meanwhile is not pushed to the wrist.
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

    /** The watch's own state item: check-in and queued request. */
    fun handleWatchState(map: DataMap) {
        noteContact()
        if (map.getBoolean(WearKeys.WANTS_SNAPSHOT, false)) serveSnapshotRequest()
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

    /** Records that a watch spoke, for the "last seen" line. Every watch is a mirror, so any watch counts. */
    fun noteContact() {
        client.recordWatchContact()
        _lastWatchContactAt.value = client.watchLastContactMillis
    }

    /** Forgets them. The facts describe an account's watch relationship, so they go when the account does. */
    fun forgetPersistedFacts() {
        prefs.edit().remove(KEY_LAST_SYNCED).apply()
        _lastSyncedAt.value = null
        _lastWatchContactAt.value = null
    }
}
