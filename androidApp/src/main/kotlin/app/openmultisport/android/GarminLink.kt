package app.openmultisport.android

import android.content.Context
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.sync.GarminSync
import app.openmultisport.core.sync.WatchKind
import app.openmultisport.core.sync.WatchSync
import app.openmultisport.link.Localization
import com.garmin.android.connectiq.ConnectIQ
import com.garmin.android.connectiq.IQApp
import com.garmin.android.connectiq.IQDevice
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/**
 * Phone side of the link to a Garmin watch, over Garmin Connect Mobile and
 * the Connect IQ companion SDK.
 *
 * The Data Layer's twin for a different wrist - see [WearLink] - with the
 * differences that shape it:
 *
 *  - Everything goes through Garmin Connect Mobile. If GCM is not installed
 *    or not signed in, there is no Garmin, whatever is on the wrist.
 *  - There is no retained "latest value" slot. A message either reaches the
 *    watch app while it is running, or GCM queues it for the next time it
 *    runs; the phone learns nothing until the watch answers. So every
 *    instruction is stamped and repeatable, and the phone commits a hand-off
 *    only on the watch's acknowledgement, exactly as with the other links.
 *  - The watch has no internet, so the attestation - the fingerprint of the
 *    server's id - is the only way its 48-hour lease is renewed.
 *
 * A process singleton for the same reason as [WearLink]: the SDK calls back
 * on its own schedule, and the custody rules must apply with no UI up.
 */
class GarminLink private constructor(context: Context) {

    companion object {
        @Volatile
        private var instance: GarminLink? = null

        fun get(context: Context): GarminLink =
            instance ?: synchronized(this) {
                instance ?: GarminLink(context.applicationContext).also { instance = it }
            }

        private const val PREFS = "open_multisport_garmin"
        private const val KEY_PENDING_TRANSFER_STAMP = "pendingTransferStamp"
        private const val KEY_PENDING_TRANSFER_DEVICE = "pendingTransferDevice"
        private const val KEY_HOLDER_DEVICE = "holderDeviceIdentifier"
        private const val KEY_LAST_CONTACT = "lastContactAt"
        private const val KEY_RECLAIM_PENDING = "reclaimPending"
        private const val KEY_ACTIVATED_ONCE = "activatedOnce"
        /** The watch app's store id - the manifest id, as the store spells it - and its page. */
        private val STORE_APP_ID: String = GarminSync.APP_ID.let { "${it.substring(0, 8)}-${it.substring(8, 12)}-${it.substring(12, 16)}-${it.substring(16, 20)}-${it.substring(20)}" }
        private val STORE_URL: String = "https://apps.garmin.com/apps/$STORE_APP_ID"
    }

    private val app = context.applicationContext
    private val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val client: OpenMultisportClient get() = CoreEnvironment.client(app)
    private val watchApp = IQApp(GarminSync.APP_ID)

    private var connectIq: ConnectIQ? = null

    /** False until the SDK has answered; before that "no Garmin" means nothing. */
    private val _isReady = MutableStateFlow(false)
    val isReady: StateFlow<Boolean> = _isReady.asStateFlow()

    /** Garmin Connect Mobile is installed and the SDK bound to it. */
    private val _isConnectMobileAvailable = MutableStateFlow(false)
    val isConnectMobileAvailable: StateFlow<Boolean> = _isConnectMobileAvailable.asStateFlow()

    /** The Garmin watches GCM knows about, with the app installed or not. */
    private val _devices = MutableStateFlow<List<GarminDevice>>(emptyList())
    val devices: StateFlow<List<GarminDevice>> = _devices.asStateFlow()

    /** Watches whose app status is being asked for right now: the sheet waits on this rather than calling a watch app-less too soon. */
    private val _probing = MutableStateFlow(0)
    /** Garmin Connect's definite word that the watch app is gone from the connected watch holding the card: the card cannot come back through it. No answer does not set it. */
    private val _holderAppMissing = MutableStateFlow(false)
    val holderAppMissing: StateFlow<Boolean> = _holderAppMissing.asStateFlow()
    val probing: StateFlow<Int> = _probing.asStateFlow()

    /** A Garmin with the watch app, connected right now. */
    val hasWatchWithApp: Boolean get() = _devices.value.any { it.appInstalled }

    private val _isTransferPending = MutableStateFlow(prefs.contains(KEY_PENDING_TRANSFER_STAMP))
    val isTransferPending: StateFlow<Boolean> = _isTransferPending.asStateFlow()

    /**
     * True from a reclaim until the watch has handed the id back: the watch
     * keeps showing the code until it hears, and it hears only with its app
     * open, so this can take a while.
     */
    private val _isReclaimPending = MutableStateFlow(prefs.getBoolean(KEY_RECLAIM_PENDING, false))
    val isReclaimPending: StateFlow<Boolean> = _isReclaimPending.asStateFlow()

    private val _lastContactAt = MutableStateFlow(prefs.getLong(KEY_LAST_CONTACT, 0L).takeIf { it > 0 })
    val lastContactAt: StateFlow<Long?> = _lastContactAt.asStateFlow()

    /** Bumped whenever custody changes from a background path, so the UI re-reads it. */
    private val _custodyRevision = MutableStateFlow(0)
    val custodyRevision: StateFlow<Int> = _custodyRevision.asStateFlow()

    data class GarminDevice(
        val identifier: Long,
        val name: String,
        val connected: Boolean,
        val appInstalled: Boolean,
    )

    private var activated = false

    /** Whether a Garmin ever took the card from this phone: enough to count as the member's choice of watch. */
    val remembersAWatch: Boolean get() = prefs.contains(KEY_HOLDER_DEVICE)

    /**
     * `activate()`, but only once the member has chosen Garmin - the same rule
     * as on iOS. Once chosen, always: a remembered Garmin is still a mirror
     * and the next hand-off's destination after the card came back.
     */
    fun activateIfChosen() {
        if (WatchChoice.current.value == WatchChoice.Kind.GARMIN || prefs.getBoolean(KEY_ACTIVATED_ONCE, false)) activate()
    }

    /** Whether the Garmin holding the card is connected right now; false when none holds it. */
    val isHolderConnected: Boolean
        get() {
            val holder = prefs.getLong(KEY_HOLDER_DEVICE, 0L)
            return holder > 0 && _devices.value.any { it.identifier == holder && it.connected }
        }

    /**
     * The card came back, or was taken back by force: the Garmin is no longer
     * the watch. The link stays, so the next hand-off goes straight to it and
     * a mirror still reaches it; what goes is the holder, the flags about it,
     * and the chosen kind.
     */
    fun forgetHolder() {
        prefs.edit().remove(KEY_PENDING_TRANSFER_STAMP).remove(KEY_PENDING_TRANSFER_DEVICE).remove(KEY_HOLDER_DEVICE).remove(KEY_RECLAIM_PENDING).apply()
        _isTransferPending.value = false
        _isReclaimPending.value = false
        _holderAppMissing.value = false
        WatchChoice.set(app, null)
    }

    /**
     * Binds to Garmin Connect Mobile. Safe to call more than once. Does
     * nothing visible when GCM is absent: the SDK reports it, the flags stay
     * false, and the transfer sheet says there is no Garmin.
     */
    fun activate() {
        if (activated) return
        activated = true
        prefs.edit().putBoolean(KEY_ACTIVATED_ONCE, true).apply()
        val sdk = ConnectIQ.getInstance(app, ConnectIQ.IQConnectType.WIRELESS)
        connectIq = sdk
        sdk.initialize(app, false, object : ConnectIQ.ConnectIQListener {
            override fun onSdkReady() {
                _isConnectMobileAvailable.value = true
                _isReady.value = true
                refreshDevices()
            }

            override fun onInitializeError(status: ConnectIQ.IQSdkErrorStatus?) {
                // GCM missing, not signed in, or a version the SDK cannot
                // talk to. Known, not an error to the member: no Garmin.
                _isConnectMobileAvailable.value = false
                _isReady.value = true
            }

            override fun onSdkShutDown() {
                _isConnectMobileAvailable.value = false
                _devices.value = emptyList()
            }
        })
    }

    /** Re-reads the device list and asks each connected watch whether it has the app. */
    fun refreshDevices() {
        val sdk = connectIq ?: return
        val known = runCatching { sdk.knownDevices ?: emptyList() }.getOrDefault(emptyList<IQDevice>())
        val list = known.map { device ->
            val status = runCatching { sdk.getDeviceStatus(device) }.getOrNull()
            GarminDevice(
                identifier = device.deviceIdentifier,
                name = device.friendlyName ?: "Garmin",
                connected = status == IQDevice.IQDeviceStatus.CONNECTED,
                appInstalled = false,
            )
        }
        _devices.value = list
        for (device in known) {
            runCatching {
                sdk.registerForDeviceEvents(device) { changed, status ->
                    update(changed.deviceIdentifier) { it.copy(connected = status == IQDevice.IQDeviceStatus.CONNECTED) }
                    if (status == IQDevice.IQDeviceStatus.CONNECTED) probeApp(changed)
                }
            }
            probeApp(device)
        }
    }

    private fun probeApp(device: IQDevice) {
        val sdk = connectIq ?: return
        _probing.value = _probing.value + 1
        val done = runCatching {
            sdk.getApplicationInfo(GarminSync.APP_ID, device, object : ConnectIQ.IQApplicationInfoListener {
                override fun onApplicationInfoReceived(appInfo: IQApp?) {
                    update(device.deviceIdentifier) { it.copy(appInstalled = true) }
                    if (device.deviceIdentifier == prefs.getLong(KEY_HOLDER_DEVICE, 0L)) _holderAppMissing.value = false
                    listen(device)
                    _probing.value = maxOf(0, _probing.value - 1)
                }

                override fun onApplicationNotInstalled(applicationId: String?) {
                    update(device.deviceIdentifier) { it.copy(appInstalled = false) }
                    // Garmin Connect's definite word about the holder: the
                    // card can never come back through a watch without the app.
                    if (device.deviceIdentifier == prefs.getLong(KEY_HOLDER_DEVICE, 0L)) _holderAppMissing.value = true
                    _probing.value = maxOf(0, _probing.value - 1)
                }
            })
        }
        if (done.isFailure) _probing.value = maxOf(0, _probing.value - 1)
    }

    private fun update(identifier: Long, change: (GarminDevice) -> GarminDevice) {
        _devices.value = _devices.value.map { if (it.identifier == identifier) change(it) else it }
    }

    /** Hears what the watch app says: check-ins, acknowledgements, the returned id. */
    private fun listen(device: IQDevice) {
        val sdk = connectIq ?: return
        runCatching {
            sdk.registerForAppEvents(device, watchApp) { from, _, message, _ ->
                for (item in message ?: emptyList<Any>()) {
                    val payload = item as? Map<*, *> ?: continue
                    val statement = GarminSync.decodeStatement(payload) ?: continue
                    handle(from, statement, wantsPhoto = payload["hasPhoto"] == false, wantsArt = payload["hasArt"] == false, isCheckIn = payload["request"] == "checkin")
                }
            }
        }
    }

    // ── Receiving ─────────────────────────────────────────────────────

    private fun handle(from: IQDevice, statement: GarminSync.WatchStatement, wantsPhoto: Boolean, wantsArt: Boolean, isCheckIn: Boolean) {
        noteContact()
        // The watch has no face or art for its profile; give it what the card
        // screen has, once, on its own.
        if (wantsPhoto || wantsArt) client.cachedSnapshot()?.let { sendMedia(it, from.deviceIdentifier, wantsPhoto, wantsArt) }
        // A launch is answered: the attestation when this Garmin holds the
        // card - the lease, the recipe and the developer flag ride with it -
        // or the mirror's sync when the phone does.
        if (isCheckIn) {
            if (client.isCardOnWatchOfKind(WatchKind.GARMIN, platformOwn = false)) sendAttest() else client.cachedSnapshot()?.let { sendSync(it) }
        }
        // The watch's own check met an expired token: sign in again through a
        // refresh, and the attestation that follows carries a fresh request.
        if (statement.needsFreshVerification) {
            scope.launch {
                client.reloadSnapshot()
                client.cachedSnapshot()?.let { reconcile(it) }
            }
        }
        val pendingTransfer = prefs.getLong(KEY_PENDING_TRANSFER_STAMP, 0L)
        if (pendingTransfer > 0 && statement.custody == CardLocation.WATCH.name && statement.custodyAtMillis >= pendingTransfer) {
            // The watch has it. Only now does the phone let go.
            if (client.cardLocation == CardLocation.PHONE) {
                client.transferToWatchOfKind(statement.deviceId, WatchKind.GARMIN)
            }
            prefs.edit()
                .remove(KEY_PENDING_TRANSFER_STAMP)
                .remove(KEY_PENDING_TRANSFER_DEVICE)
                .putLong(KEY_HOLDER_DEVICE, from.deviceIdentifier)
                .apply()
            _isTransferPending.value = false
            custodyChanged()
        }
        statement.returnedInstallationId?.let { returned ->
            if (client.acceptReturnedInstallationId(returned)) {
                // Custody follows the id: a return called off, then answered
                // by the watch after all, still ends with the card here.
                if (client.cardLocation == CardLocation.WATCH) client.reclaimToPhone()
                prefs.edit().remove(KEY_RECLAIM_PENDING).apply()
                _isReclaimPending.value = false
                custodyChanged()
                // A plain sync so the watch sees the phone has the id and
                // drops the copy it kept for the answer - and the Garmin is
                // no longer the watch.
                client.cachedSnapshot()?.let { sendSync(it) }
                forgetHolder()
            } else {
                println("[garmin-sync] the watch returned an id that is not this phone's; ignoring")
            }
        }
        // A watch that still believes it holds a card the phone has taken
        // back - it was asleep for the reclaim, and hears only with its app
        // open - is told again, on this contact.
        if (statement.custody == CardLocation.WATCH.name && client.cardLocation == CardLocation.PHONE && !_isTransferPending.value) {
            client.cachedSnapshot()?.let { sendSync(it) }
        }
        if (statement.wantsSnapshot) {
            scope.launch {
                val snapshot = client.cachedSnapshot() ?: return@launch
                reconcile(snapshot)
            }
        }
    }

    /**
     * What every fresh snapshot goes through when a Garmin is in the picture.
     * The device-binding verdict is the phone's ([WearLink.reconcile] makes
     * it); this only speaks to the Garmin about it. Returns nothing: there is
     * no mirror mode on a Garmin, so a card on the phone sends only a sync
     * saying so when the watch is the one that had it.
     */
    fun reconcile(snapshot: CardSnapshot) {
        if (!client.isCardOnWatchOfKind(WatchKind.GARMIN, platformOwn = false)) {
            // Custody is on the phone (or on another kind of watch). Tell a
            // Garmin that held the card before, so it clears its outbox.
            // Not this Garmin's card: the mirror's refresh while the phone
            // holds it, or the word that it went elsewhere - the sync either
            // way, so the watch never keeps a credential it should not.
            if (hasWatchWithApp) sendSync(snapshot)
            return
        }
        if (client.isDeviceSuperseded) {
            sendRevoke(WatchSync.REASON_CARD_ELSEWHERE)
            return
        }
        sendAttest()
    }

    // ── Sending ───────────────────────────────────────────────────────

    /** The hand-off. Custody moves only on the watch's acknowledgement. */
    fun sendTransfer(snapshot: CardSnapshot, device: GarminDevice): Boolean {
        val stamp = System.currentTimeMillis()
        val message = GarminSync.encodeTransfer(snapshot, stamp, Localization.effective(app).code) ?: return false
        prefs.edit()
            .putLong(KEY_PENDING_TRANSFER_STAMP, stamp)
            .putString(KEY_PENDING_TRANSFER_DEVICE, device.identifier.toString())
            .apply()
        _isTransferPending.value = true
        send(message + cardDetails(snapshot) + verifyFields(), device.identifier)
        return true
    }

    /** Opens the watch app's page on the Connect IQ store, in Garmin Connect through the SDK where it can, else in the browser. */
    fun openStore(context: Context) {
        val sdk = connectIq
        val opened = sdk != null && runCatching { sdk.openStore(STORE_APP_ID); true }.getOrDefault(false)
        if (!opened) {
            context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(STORE_URL)).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    /** The Garmin holding the card, by the SDK's identifier for it. */
    val holderDeviceIdentifier: Long? get() = prefs.getLong(KEY_HOLDER_DEVICE, 0L).takeIf { it > 0 }

    /**
     * The return called off before the watch answered. The watch may still
     * have taken the reclaim and be holding the id for us; its next statement
     * then brings the id home and custody follows it.
     */
    fun cancelReclaim() {
        prefs.edit().remove(KEY_RECLAIM_PENDING).apply()
        _isReclaimPending.value = false
    }

    fun sendReclaim(stamp: Long) {
        prefs.edit().remove(KEY_PENDING_TRANSFER_STAMP).remove(KEY_PENDING_TRANSFER_DEVICE).putBoolean(KEY_RECLAIM_PENDING, true).apply()
        _isTransferPending.value = false
        _isReclaimPending.value = true
        val snapshot = client.cachedSnapshot()
        val message = GarminSync.encodeSync(snapshot, stamp, Localization.effective(app).code, phoneHoldsInstallationId = client.installationId != null)
        send((if (snapshot != null) message + cardDetails(snapshot) else message) + verifyFields())
        // The holder probed again: whether the app is still on it decides
        // what the sheet can offer while the watch is not answering.
        val holder = prefs.getLong(KEY_HOLDER_DEVICE, 0L)
        connectIq?.let { sdk ->
            runCatching { sdk.knownDevices ?: emptyList() }.getOrDefault(emptyList<IQDevice>())
                .firstOrNull { it.deviceIdentifier == holder }?.let { probeApp(it) }
        }
    }

    private fun sendSync(snapshot: CardSnapshot) {
        // No mirror on a Garmin: the sync carries no credential, so with the
        // card on the phone the watch shows where the code is and nothing
        // else. Tried, and dropped - the watch's view of the phone's reach
        // through Garmin Connect was never trustworthy enough for a code.
        send(GarminSync.encodeSync(snapshot, client.custodyChangedAtMillis, Localization.effective(app).code, phoneHoldsInstallationId = client.installationId != null) + cardDetails(snapshot) + verifyFields())
    }


    /** When each picture last went to each watch: a watch that acknowledges a picture-only message before the next picture lands would otherwise ask for that one again. */
    private val mediaSentAt = mutableMapOf<String, Long>()

    /**
     * The photo and the art, each in a message of its own, once the watch has
     * said it lacks them. Never with the hand-off itself: the pictures are
     * fifteen kilobytes, the better part of a minute over the Connect IQ
     * link, and the member is standing at a desk. The card goes first, small;
     * the face follows while the sheet is already closed.
     */
    private fun sendMedia(snapshot: CardSnapshot, deviceIdentifier: Long, photo: Boolean, art: Boolean) {
        for ((wantPhoto, wantArt) in listOf(photo to false, false to art)) {
            if (!wantPhoto && !wantArt) continue
            val key = "$deviceIdentifier-" + if (wantPhoto) "photo" else "art"
            val now = System.currentTimeMillis()
            if (now - (mediaSentAt[key] ?: 0L) < 120_000L) continue
            val fields = mediaFields(snapshot, wantPhoto, wantArt)
            if (fields.isEmpty()) continue
            mediaSentAt[key] = now
            send(mapOf<String, Any>(GarminSync.PROTOCOL_KEY to GarminSync.PROTOCOL_VERSION) + fields, deviceIdentifier)
        }
    }

    /** The request the watch may make itself to check the registration, as the shared core's provider writes it down; empty when signed out. */
    private fun verifyFields(): Map<String, Any> = buildMap {
        client.garminVerification()?.let { put(GarminSync.VERIFY_KEY, GarminSync.encodeVerification(it)) }
        // And the sign-in the watch makes itself once that token expires: the
        // member's credentials on the watch, by the member's choice.
        client.garminSignIn()?.let { put(GarminSync.LOGIN_KEY, GarminSync.encodeSignIn(it)) }
    }

    /** The profile's small print, with every message: the card's status by name, and the visits used and left this period. */
    private fun cardDetails(snapshot: CardSnapshot): Map<String, Any> = buildMap {
        put("cardStatus", snapshot.card.status.name)
        // The photo's standing too: a rejected or unchecked photo withholds
        // the code on the watch, as on the other watches.
        snapshot.photoVerificationStatus?.let { put("photoStatus", it.name) }
        snapshot.usage?.let { usage ->
            put("visitsUsed", usage.visitsUsed)
            usage.visitsRemaining?.let { put("visitsRemaining", it) }
        }
    }

    /** The photo and the card's art, whichever are asked for and at hand. */
    private fun mediaFields(snapshot: CardSnapshot, photo: Boolean, art: Boolean): Map<String, Any> = buildMap {
        if (photo) putAll(photoFields(snapshot))
        if (art) snapshot.card.imageUrl?.let { RemoteImageCache.load(app, it) }?.let { putAll(GarminPhoto.artFields(it)) }
    }

    /**
     * The member's photo for the watch's card page, sourced the way the Wear
     * OS watch's is: the locally chosen avatar, else the card's own photo if
     * the card screen has cached it. Never fetched from here - the sync after
     * the screen has it carries it. Empty when there is none.
     */
    private fun photoFields(snapshot: CardSnapshot): Map<String, Any> {
        val account = snapshot.member?.id ?: snapshot.card.id
        val image = AvatarStore.load(app, client.providerId, account)
            ?: snapshot.card.photoUrl?.let { RemoteImageCache.load(app, it) }
            ?: return emptyMap()
        return GarminPhoto.fields(image)
    }

    fun sendRevoke(reason: String, stamp: Long = System.currentTimeMillis()) {
        send(GarminSync.encodeRevoke(stamp, reason, client.serverFingerprint, Localization.effective(app).code))
    }

    /**
     * The member closed the sheet before the watch took the card: the hand-off
     * is withdrawn. Garmin Connect may still deliver it, so the watch is told,
     * with a stamp newer than the hand-off's, that the card is on the phone -
     * and its stamp guard then drops the hand-off.
     */
    /**
     * The developer's reset: every flag about a Garmin forgotten, as a fresh
     * install would have it. The watch itself is not told; it keeps whatever
     * it holds.
     */
    fun resetConnection() {
        prefs.edit().clear().apply()
        _isTransferPending.value = false
        _isReclaimPending.value = false
        _lastContactAt.value = null
    }

    fun cancelTransfer() {
        val device = prefs.getString(KEY_PENDING_TRANSFER_DEVICE, null)?.toLongOrNull()
        prefs.edit().remove(KEY_PENDING_TRANSFER_STAMP).remove(KEY_PENDING_TRANSFER_DEVICE).apply()
        _isTransferPending.value = false
        val message = GarminSync.encodeSync(client.cachedSnapshot(), System.currentTimeMillis(), Localization.effective(app).code, phoneHoldsInstallationId = client.installationId != null)
        send(message + verifyFields(), device)
    }

    fun sendSignOut() {
        prefs.edit().clear().apply()
        _isTransferPending.value = false
        _isReclaimPending.value = false
        _lastContactAt.value = null
        send(GarminSync.encodeSignOut(System.currentTimeMillis()))
    }

    /** The lease renewal, to the watch holding the card. */
    fun sendAttest() {
        val attestation = client.attestation() ?: return
        val message = GarminSync.encodeAttest(attestation.fingerprint, attestation.verifiedAtMillis, client.custodyChangedAtMillis)
        // The profile's small print rides with every refresh, and so does the
        // request the watch may make itself, with the session as it stands.
        val snapshot = client.cachedSnapshot()
        send((if (snapshot != null) message + cardDetails(snapshot) else message) + verifyFields())
    }

    /** To the holder, or to one named device; to every connected Garmin with the app when neither is known. */
    private fun send(message: Map<String, Any>, deviceIdentifier: Long? = null) {
        val sdk = connectIq ?: return
        val target = deviceIdentifier ?: prefs.getLong(KEY_HOLDER_DEVICE, 0L).takeIf { it > 0 }
        // The phone's developer mode rides with every message, the gate for
        // the watch's own diagnostics.
        val message = message + ("developer" to CoreEnvironment.developerMode(app))
        val devices = runCatching { sdk.knownDevices ?: emptyList() }.getOrDefault(emptyList<IQDevice>())
            .filter { target == null || it.deviceIdentifier == target }
        for (device in devices) {
            runCatching {
                sdk.sendMessage(device, watchApp, message) { _, _, status ->
                    if (status != ConnectIQ.IQMessageStatus.SUCCESS) {
                        println("[garmin-sync] send to ${device.friendlyName}: $status")
                    }
                }
            }.onFailure { println("[garmin-sync] send failed: $it") }
        }
    }

    private fun noteContact() {
        val now = System.currentTimeMillis()
        prefs.edit().putLong(KEY_LAST_CONTACT, now).apply()
        _lastContactAt.value = now
        client.recordWatchContact()
    }

    fun custodyChanged() {
        _custodyRevision.value = _custodyRevision.value + 1
    }

    fun shutdown() {
        runCatching { connectIq?.unregisterAllForEvents() }
        runCatching { connectIq?.shutdown(app) }
        connectIq = null
        activated = false
    }
}
