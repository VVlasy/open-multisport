package app.openmultisport.android

import android.content.Context
import android.content.Intent
import android.net.Uri
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.sync.GarminSync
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
 * Phone side of the link to Garmin watches, over Garmin Connect Mobile and
 * the Connect IQ companion SDK.
 *
 * Every Garmin with the app is a mirror, like the Wear OS watch: [WearLink]
 * makes the device-binding verdict for every snapshot and hands the result
 * here - a sync, a revoke or a sign-out - and this sends the same to each
 * Garmin. Nothing is handed over exclusively and nothing comes back.
 *
 * What makes it differ from the Data Layer:
 *  - Everything goes through Garmin Connect Mobile. Without it installed and
 *    signed in there is no Garmin, whatever is on the wrist.
 *  - There is no retained "latest value" slot. A message reaches the watch
 *    app while it runs, or Garmin Connect queues it for the next launch. So
 *    every message is stamped and safe to repeat, and the watch's check-in on
 *    launch is answered with the phone's current state - which is how a watch
 *    that slept through a sign-out still hears of it.
 *
 * A process singleton for the same reason as [WearLink]: the SDK calls back
 * on its own schedule, with no UI up.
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
        private const val KEY_LAST_CONTACT = "lastContactAt"
        // Written by the single-device 1.3 betas. Cleared on first activation; nothing reads them.
        private val LEGACY_KEYS = listOf(
            "pendingTransferStamp", "pendingTransferDevice", "holderDeviceIdentifier",
            "reclaimPending", "activatedOnce",
        )

        /** The watch app's store id - the manifest id, as the store spells it - and its page. */
        private val STORE_APP_ID: String = GarminSync.APP_ID.let {
            "${it.substring(0, 8)}-${it.substring(8, 12)}-${it.substring(12, 16)}-${it.substring(16, 20)}-${it.substring(20)}"
        }
        private val STORE_URL: String = "https://apps.garmin.com/apps/$STORE_APP_ID"

        /** A picture is not sent to the same watch twice within this, while the first is still on its way. */
        private const val MEDIA_RESEND_MILLIS = 120_000L

        /** An unchanged sync is broadcast at most this often. */
        private const val SYNC_REPEAT_MILLIS = 30 * 60_000L
    }

    private val app = context.applicationContext
    private val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val client: OpenMultisportClient get() = CoreEnvironment.client(app)
    private val watchApp = IQApp(GarminSync.APP_ID)

    private var connectIq: ConnectIQ? = null
    private var activated = false

    /** False until the SDK has answered; before that "no Garmin" means nothing. */
    private val _isReady = MutableStateFlow(false)
    val isReady: StateFlow<Boolean> = _isReady.asStateFlow()

    /** Garmin Connect Mobile is installed and the SDK bound to it. */
    private val _isConnectMobileAvailable = MutableStateFlow(false)
    val isConnectMobileAvailable: StateFlow<Boolean> = _isConnectMobileAvailable.asStateFlow()

    /** The Garmin watches Garmin Connect knows about, with the app installed or not. */
    private val _devices = MutableStateFlow<List<GarminDevice>>(emptyList())
    val devices: StateFlow<List<GarminDevice>> = _devices.asStateFlow()

    private val _lastContactAt = MutableStateFlow(prefs.getLong(KEY_LAST_CONTACT, 0L).takeIf { it > 0 })
    val lastContactAt: StateFlow<Long?> = _lastContactAt.asStateFlow()

    data class GarminDevice(
        val identifier: Long,
        val name: String,
        val connected: Boolean,
        val appInstalled: Boolean,
    )

    /**
     * Binds to Garmin Connect Mobile. Safe to call more than once. Silent when
     * Garmin Connect is absent: the SDK reports it without UI, the flags stay
     * false, and nothing is sent.
     */
    fun activate() {
        if (activated) return
        activated = true
        prefs.edit().apply { LEGACY_KEYS.forEach(::remove) }.apply()
        val sdk = ConnectIQ.getInstance(app, ConnectIQ.IQConnectType.WIRELESS)
        connectIq = sdk
        runCatching {
            sdk.initialize(app, false, object : ConnectIQ.ConnectIQListener {
                override fun onSdkReady() {
                    _isConnectMobileAvailable.value = true
                    _isReady.value = true
                    refreshDevices()
                }

                override fun onInitializeError(status: ConnectIQ.IQSdkErrorStatus?) {
                    // Garmin Connect missing, not signed in, or a version the
                    // SDK cannot talk to. Not an error to the member: no Garmin.
                    _isConnectMobileAvailable.value = false
                    _isReady.value = true
                }

                override fun onSdkShutDown() {
                    _isConnectMobileAvailable.value = false
                    _devices.value = emptyList()
                }
            })
        }.onFailure {
            _isReady.value = true
            println("[garmin-sync] initialize failed: $it")
        }
    }

    /** Re-reads the device list and asks each watch whether it has the app. */
    fun refreshDevices() {
        val sdk = connectIq ?: return
        val known = knownDevices(sdk)
        _devices.value = known.map { device ->
            val status = runCatching { sdk.getDeviceStatus(device) }.getOrNull()
            GarminDevice(
                identifier = device.deviceIdentifier,
                name = device.friendlyName ?: "Garmin",
                connected = status == IQDevice.IQDeviceStatus.CONNECTED,
                appInstalled = _devices.value.firstOrNull { it.identifier == device.deviceIdentifier }?.appInstalled ?: false,
            )
        }
        for (device in known) {
            runCatching {
                sdk.registerForDeviceEvents(device) { changed, status ->
                    val connected = status == IQDevice.IQDeviceStatus.CONNECTED
                    update(changed.deviceIdentifier) { it.copy(connected = connected) }
                    if (connected) probeApp(changed)
                }
            }
            probeApp(device)
        }
    }

    private fun knownDevices(sdk: ConnectIQ): List<IQDevice> =
        runCatching { sdk.knownDevices ?: emptyList() }.getOrDefault(emptyList())

    private fun probeApp(device: IQDevice) {
        val sdk = connectIq ?: return
        runCatching {
            sdk.getApplicationInfo(GarminSync.APP_ID, device, object : ConnectIQ.IQApplicationInfoListener {
                override fun onApplicationInfoReceived(appInfo: IQApp?) {
                    update(device.deviceIdentifier) { it.copy(appInstalled = true) }
                    listen(device)
                }

                override fun onApplicationNotInstalled(applicationId: String?) {
                    update(device.deviceIdentifier) { it.copy(appInstalled = false) }
                }
            })
        }
    }

    private fun update(identifier: Long, change: (GarminDevice) -> GarminDevice) {
        _devices.value = _devices.value.map { if (it.identifier == identifier) change(it) else it }
    }

    /** Hears what the watch app says: check-ins, acknowledgements, snapshot requests. */
    private fun listen(device: IQDevice) {
        val sdk = connectIq ?: return
        runCatching {
            sdk.registerForAppEvents(device, watchApp) { from, _, message, _ ->
                for (item in message ?: emptyList<Any>()) {
                    val payload = item as? Map<*, *> ?: continue
                    val statement = GarminSync.decodeStatement(payload) ?: continue
                    handle(from, statement)
                }
            }
        }
    }

    // ── Receiving ─────────────────────────────────────────────────────

    private fun handle(from: IQDevice, statement: GarminSync.WatchStatement) {
        noteContact()
        val snapshot = client.cachedSnapshot()
        // The watch lacks the face or the art for its card page: each goes
        // on its own, after the card, small things first.
        if (snapshot != null && (!statement.hasPhoto || !statement.hasArt)) {
            sendMedia(snapshot, from.deviceIdentifier, photo = !statement.hasPhoto, art = !statement.hasArt)
        }
        when {
            // A launch, or a request: answer with the phone's state as it is
            // now. A watch that slept through a sign-out or a revoke hears it
            // here, and one that missed a sync gets the card.
            statement.isCheckIn || statement.wantsSnapshot -> answer(from.deviceIdentifier, refresh = statement.wantsSnapshot)
            else -> Unit
        }
    }

    private fun answer(deviceIdentifier: Long, refresh: Boolean) {
        if (!client.isSignedIn) {
            send(GarminSync.encodeSignOut(System.currentTimeMillis()), deviceIdentifier)
            return
        }
        if (refresh) {
            // The same verdict as every other snapshot, through the Wear link:
            // it decides sync or revoke, and that reaches every Garmin too.
            WearLink.get(app).serveSnapshotRequest()
            return
        }
        val snapshot = client.cachedSnapshot() ?: return
        // The verdict, through the Wear link: it decides sync or revoke and
        // tells every watch. This watch is then answered directly with the
        // sync, past the repeat guard, if the card may reach the wrist.
        if (WearLink.get(app).reconcile(snapshot)) {
            send(GarminSync.encodeSync(snapshot, client.custodyChangedAtMillis, language()), deviceIdentifier)
        }
    }

    // ── Sending ───────────────────────────────────────────────────────

    /** The last broadcast sync and when it went, so the same card is not queued on the watch again and again. */
    private var lastSync: Pair<Map<String, Any>, Long>? = null

    /**
     * The card, to every Garmin with the app. Called by [WearLink] once the
     * snapshot may reach the wrist - which is on every refresh, so a sync
     * identical to the one sent in the last [SYNC_REPEAT_MILLIS] is skipped:
     * Garmin Connect queues each one for a watch whose app is closed. A
     * launch's check-in is answered regardless.
     */
    fun sendSync(snapshot: CardSnapshot) {
        val message = GarminSync.encodeSync(snapshot, client.custodyChangedAtMillis, language())
        val now = System.currentTimeMillis()
        val last = lastSync
        if (last != null && last.first == message && now - last.second < SYNC_REPEAT_MILLIS) return
        lastSync = message to now
        send(message)
    }

    /** The card is not usable here; every Garmin drops the id. */
    fun sendRevoke(reason: String, stamp: Long) {
        lastSync = null
        send(GarminSync.encodeRevoke(stamp, reason, language()))
    }

    /** The account is gone; every Garmin keeps nothing. */
    fun sendSignOut(stamp: Long) {
        prefs.edit().remove(KEY_LAST_CONTACT).apply()
        _lastContactAt.value = null
        lastSync = null
        send(GarminSync.encodeSignOut(stamp))
    }

    /** Opens the watch app's page on the Connect IQ store, in Garmin Connect where it can, else in the browser. */
    fun openStore(context: Context) {
        val sdk = connectIq
        val opened = sdk != null && runCatching { sdk.openStore(STORE_APP_ID); true }.getOrDefault(false)
        if (!opened) {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(STORE_URL)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    private fun language(): String = Localization.effective(app).code

    /** When each picture last went to each watch, so a quick second ask does not send it twice. */
    private val mediaSentAt = mutableMapOf<String, Long>()

    /**
     * The photo and the art, each in a message of its own, once the watch has
     * said it lacks them. Never with the sync: the pictures are fifteen
     * kilobytes, the better part of a minute over the Connect IQ link.
     */
    private fun sendMedia(snapshot: CardSnapshot, deviceIdentifier: Long, photo: Boolean, art: Boolean) {
        val now = System.currentTimeMillis()
        if (photo && now - (mediaSentAt["$deviceIdentifier-photo"] ?: 0L) >= MEDIA_RESEND_MILLIS) {
            photoFields(snapshot).takeIf { it.isNotEmpty() }?.let {
                mediaSentAt["$deviceIdentifier-photo"] = now
                send(mapOf<String, Any>(GarminSync.PROTOCOL_KEY to GarminSync.PROTOCOL_VERSION) + it, deviceIdentifier)
            }
        }
        if (art && now - (mediaSentAt["$deviceIdentifier-art"] ?: 0L) >= MEDIA_RESEND_MILLIS) {
            snapshot.card.imageUrl?.let { RemoteImageCache.load(app, it) }?.let { image ->
                mediaSentAt["$deviceIdentifier-art"] = now
                send(mapOf<String, Any>(GarminSync.PROTOCOL_KEY to GarminSync.PROTOCOL_VERSION) + GarminPhoto.artFields(image), deviceIdentifier)
            }
        }
    }

    /**
     * The member's photo, sourced the way the Wear OS watch's is: the locally
     * chosen avatar, else the card's own photo if the card screen has cached
     * it. Never fetched from here. Empty when there is none.
     */
    private fun photoFields(snapshot: CardSnapshot): Map<String, Any> {
        val account = snapshot.member?.id ?: snapshot.card.id
        val image = AvatarStore.load(app, client.providerId, account)
            ?: snapshot.card.photoUrl?.let { RemoteImageCache.load(app, it) }
            ?: return emptyMap()
        return GarminPhoto.fields(image)
    }

    /** To one named watch, or to every known Garmin when none is named. */
    private fun send(message: Map<String, Any>, deviceIdentifier: Long? = null) {
        val sdk = connectIq ?: return
        // The phone's developer mode rides with every message: the gate for
        // the watch's own diagnostics.
        val payload = message + (GarminSync.DEVELOPER_KEY to CoreEnvironment.developerMode(app))
        val targets = knownDevices(sdk).filter { deviceIdentifier == null || it.deviceIdentifier == deviceIdentifier }
        for (device in targets) {
            runCatching {
                sdk.sendMessage(device, watchApp, payload) { _, _, status ->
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
}
