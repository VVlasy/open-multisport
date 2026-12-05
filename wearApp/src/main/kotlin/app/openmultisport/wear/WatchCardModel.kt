package app.openmultisport.wear

import android.app.Application
import android.graphics.Bitmap
import android.os.Build
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.SystemClock
import app.openmultisport.core.code.CheckInCodeEngine
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceIdentityMode
import app.openmultisport.core.model.DeviceInfo
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.core.net.ApiClient
import app.openmultisport.core.provider.multisport.MultisportEndpoints
import app.openmultisport.core.provider.multisport.MultisportProvider
import app.openmultisport.core.sync.WatchLease
import app.openmultisport.core.sync.WatchSync
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.withContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Watch-side model, the twin of `WatchCardModel.swift`.
 *
 * In mirror mode it shows whatever the phone sent, while the phone is nearby.
 * Transferred, it holds the card outright and can refresh against the API on
 * its own. Revoked, it keeps the card but refuses to draw a code.
 */
class WatchCardModel(application: Application) : AndroidViewModel(application) {

    enum class PhonePresence { PRESENT, CHECKING, AWAY }

    /** Where a snapshot came from decides whether the device binding is being *told* to us or *checked* against. */
    enum class SnapshotSource { PHONE, API, CACHE }

    enum class Unavailable {
        SIGNED_OUT, REVOKED_ELSEWHERE, REVOKED_NOT_SET_UP, REVOKED, CARD_ELSEWHERE, LEASE_EXPIRED,
        PHONE_AWAY, PHOTO_REJECTED, PHOTO_PENDING, ON_PHONE,
    }

    enum class PhotoWarning { REJECTED, PENDING }

    data class UiState(
        val snapshot: CardSnapshot? = null,
        val code: RenderedCode? = null,
        val avatar: Bitmap? = null,
        val cardArt: Bitmap? = null,
        val flags: WearStore.Flags = WearStore.Flags(),
        /** This watch's own refresh found the card registered to a different device than the one it holds. */
        val isCardElsewhere: Boolean = false,
        /**
         * Whether the 48-hour lease on a transferred card is still running:
         * someone - the phone, or this watch against the server - confirmed
         * the registration within the window. Re-read on every tick, since it
         * expires on its own. True for a mirror, which has no lease.
         */
        val isLeaseValid: Boolean = true,
        /** When the lease runs out, for the screen to say so ahead of time. Null for a mirror. */
        val leaseExpiresAtMillis: Long? = null,
        val phonePresence: PhonePresence = PhonePresence.CHECKING,
        /** True once the doubt has lasted long enough to be worth admitting to. */
        val isPhoneUncertain: Boolean = false,
        val isRefreshing: Boolean = false,
        val nextCodeRefreshAtMillis: Long? = null,
        /** The phone's developer mode, as last sent: the gate for the developer page. */
        val isDeveloper: Boolean = false,
        /** The developer page's last look at the server, in a sentence. */
        val serverTest: String? = null,
    ) {
        val isTransferred: Boolean get() = flags.transferred
        val isRevoked: Boolean get() = flags.revoked
        val isSignedOut: Boolean get() = flags.signedOut
        val isRevokeAcknowledged: Boolean get() = flags.acknowledged

        /** Only the three states the server actually reports count as unfinished. */
        val isPhotoUnvalidated: Boolean
            get() = when (snapshot?.photoVerificationStatus) {
                PhotoVerificationStatus.REJECTED, PhotoVerificationStatus.UNVERIFIED, PhotoVerificationStatus.REVERIFICATION -> true
                else -> false
            }

        val isPhotoRejected: Boolean get() = snapshot?.photoVerificationStatus == PhotoVerificationStatus.REJECTED

        val isLiveCode: Boolean
            get() = when (val credential = snapshot?.credential) {
                is CheckInCredential.Multisport -> true
                is CheckInCredential.Rotating -> credential.periodSeconds <= 2
                else -> false
            }

        val codeRefreshIntervalMillis: Long get() = if (isLiveCode) LIVE_CODE_INTERVAL_MILLIS else 1_000L

        /**
         * Whether the code may be shown here at all. A transferred watch holds
         * the card and shows it come what may. Otherwise the phone is the
         * holder and this is only a mirror, so the code is shown while the
         * phone is nearby and not otherwise.
         */
        val canShowCode: Boolean
            get() {
                if (isRevoked) return false
                if (isSignedOut) return false
                if (isCardElsewhere) return false
                // Stricter than the phone, deliberately: a wrist at a turnstile
                // has no face to show and nothing to argue with.
                if (isPhotoUnvalidated) return false
                // A transferred watch holds the id and could mint codes for
                // ever; the lease is what makes it stop and ask whether the
                // registration is still its own.
                if (isTransferred) return isLeaseValid
                if (phonePresence == PhonePresence.PRESENT) return true
                // Still checking: entitled to keep the code only when the phone
                // was not known to be away.
                return phonePresence == PhonePresence.CHECKING && !isPhoneUncertain
            }

        /** The card is this watch's, but nobody has confirmed that for 48 hours. */
        val isLeaseExpired: Boolean get() = isTransferred && !isLeaseValid

        /** Red for the states needing action; yellow for the ones that resolve on their own. */
        val unavailableIsSerious: Boolean get() = isRevoked || isCardElsewhere || isPhotoRejected || isSignedOut

        /** The mirror's phone is settled-away and nothing graver is going on. */
        val isPhoneAwayState: Boolean get() = !isTransferred && phonePresence == PhonePresence.AWAY && !unavailableIsSerious

        /** Show the spinner only where the code could actually be withheld. */
        val isConfirmingPhone: Boolean get() = !isTransferred && isPhoneUncertain

        val holderName: String? get() = snapshot?.card?.holderName ?: snapshot?.member?.displayName

        val unavailable: Unavailable
            get() = when {
                isSignedOut -> Unavailable.SIGNED_OUT
                isRevoked -> when {
                    flags.cardElsewhere -> Unavailable.REVOKED_ELSEWHERE
                    flags.notSetUp -> Unavailable.REVOKED_NOT_SET_UP
                    else -> Unavailable.REVOKED
                }
                isCardElsewhere -> Unavailable.CARD_ELSEWHERE
                isLeaseExpired -> Unavailable.LEASE_EXPIRED
                // The phone being out of reach outranks the photo states.
                !isTransferred && phonePresence == PhonePresence.AWAY -> Unavailable.PHONE_AWAY
                isPhotoRejected -> Unavailable.PHOTO_REJECTED
                isPhotoUnvalidated -> Unavailable.PHOTO_PENDING
                else -> Unavailable.ON_PHONE
            }

        /** What to say about the photo under the profile, or null when the banner over the code already says it. */
        val photoWarning: PhotoWarning?
            get() {
                if (isPhotoUnvalidated && !isRevoked && !isCardElsewhere) return null
                return when (snapshot?.photoVerificationStatus) {
                    PhotoVerificationStatus.REJECTED -> PhotoWarning.REJECTED
                    PhotoVerificationStatus.UNVERIFIED, PhotoVerificationStatus.REVERIFICATION -> PhotoWarning.PENDING
                    else -> null
                }
            }
    }

    companion object {
        /** Three seconds is what the official app uses. */
        const val LIVE_CODE_INTERVAL_MILLIS = 3_000L

        /** Long enough to cover a wake, short enough that walking away is noticed while you are still looking. */
        const val REACHABILITY_GRACE_MILLIS = 3_000L

        /** The spinner lags the grace period, or it would appear on nearly every wrist raise. */
        const val SPINNER_DELAY_MILLIS = 1_200L

        /** A glyph that twitches and stops reads as a failure. */
        const val MINIMUM_SPIN_MILLIS = 800L
    }

    private val app: Application get() = getApplication()
    private val store = WearStore(application)
    private val link = WatchLink(application)

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state.asStateFlow()

    /** Once per run, so the language rebuild cannot re-present the sheet. */
    var hasAnnouncedUnavailable = false

    private var ticker: Job? = null
    private var graceJob: Job? = null
    private var spinnerJob: Job? = null
    private var isPhoneConnected = false

    init {
        // Custody before the card, not after: the device-binding check only
        // compares while transferred, so it has to know that first.
        _state.update { it.copy(flags = store.readFlags(), isDeveloper = store.readDeveloper(), avatar = store.readAvatar(), cardArt = store.readCardArt()) }
        store.readSnapshot()?.let { apply(it, SnapshotSource.CACHE) }
        viewModelScope.launch { WearState.revision.drop(1).collect { reloadFromStore() } }
        viewModelScope.launch { WearState.phoneConnected.collect { connected -> if (connected != null) onReachability(connected) } }
    }

    /**
     * Called when the app comes to the front. A code derived from the clock is
     * stale the moment the app stops recomputing it, so waking redraws at
     * once; custody can have changed while the app was suspended, so it is
     * re-read; and every activation is a check-in worth recording.
     */
    fun resume() {
        syncCustody()
        resumePresence()
        recompute()
        startTicking()
        checkIn()
    }

    /** Nothing worth drawing while the screen is off. The presence state is kept. */
    fun suspend() {
        ticker?.cancel()
        ticker = null
        graceJob?.cancel()
        graceJob = null
        spinnerJob?.cancel()
        spinnerJob = null
    }

    fun acknowledgeRevoke() {
        val flags = store.readFlags().copy(acknowledged = true)
        store.writeFlags(flags)
        _state.update { it.copy(isDeveloper = store.readDeveloper(), flags = flags) }
    }

    fun refresh() {
        val startedAt = System.currentTimeMillis()
        _state.update { it.copy(isRefreshing = true) }
        viewModelScope.launch {
            if (_state.value.isTransferred) {
                refreshFromApi()
            } else {
                val connected = link.isPhoneConnected()
                onReachability(connected)
                if (connected) link.requestSnapshotNow()
                publishState(wantsSnapshot = true)
            }
            val remaining = MINIMUM_SPIN_MILLIS - (System.currentTimeMillis() - startedAt)
            if (remaining > 0) delay(remaining)
            _state.update { it.copy(isRefreshing = false) }
        }
    }

    // ── Custody ───────────────────────────────────────────────────────

    /** The whole store, re-read: the listener service wrote it. */
    private fun reloadFromStore() {
        syncCustody()
        _state.update { it.copy(avatar = store.readAvatar(), cardArt = store.readCardArt()) }
        val snapshot = store.readSnapshot()
        if (snapshot != null) apply(snapshot, SnapshotSource.PHONE)
    }

    /** Pulls every custody flag from the store at once; the only place custody comes from after init. */
    private fun syncCustody() {
        val flags = store.readFlags()
        val becameRevoked = flags.revoked && !_state.value.flags.revoked
        _state.update { it.copy(isDeveloper = store.readDeveloper(), flags = flags) }
        if (flags.signedOut) {
            // Nothing survives a sign-out. The receiver has already deleted the
            // files; this drops what is still in memory.
            _state.update { it.copy(snapshot = null, code = null, avatar = null, cardArt = null, isCardElsewhere = false) }
        }
        if (becameRevoked) {
            // The card is kept, not dropped: `canShowCode` refuses to draw one
            // while revoked, and keeping the photo and number means the screen
            // can explain itself instead of going blank.
            _state.update { it.copy(isCardElsewhere = false) }
        }
        updatePresence()
    }

    /**
     * Tells the phone the watch is alive and what it believes. Nothing else
     * does this once the card has been transferred - the watch stops asking
     * for snapshots - so without it the phone would show the watch as
     * disconnected the moment the display slept, and would offer to revoke a
     * watch in daily use after 48 hours.
     */
    private fun checkIn() {
        viewModelScope.launch {
            // Whatever the phone last retained, in case the listener was not
            // around to hear it land. Off the main thread: the receiver reads
            // assets, and that blocks.
            withContext(Dispatchers.IO) {
                val receiver = WatchReceiver(app)
                for (item in link.readRetainedItems()) receiver.handle(item)
            }
            val flags = _state.value.flags
            val wants = !flags.transferred && !flags.signedOut && !flags.revoked
            publishState(wantsSnapshot = wants)
            val connected = link.isPhoneConnected()
            onReachability(connected)
            if (connected) {
                link.sendCheckIn()
                if (wants) link.requestSnapshotNow()
            }
        }
    }

    private suspend fun publishState(wantsSnapshot: Boolean) {
        val flags = _state.value.flags
        val custody = when {
            flags.signedOut -> WatchSync.SIGNED_OUT
            flags.revoked -> CardLocation.REVOKED.name
            flags.transferred -> CardLocation.WATCH.name
            else -> CardLocation.PHONE.name
        }
        link.publishState(custody, store.readCustodyStamp(), wantsSnapshot)
    }

    // ── Independence ──────────────────────────────────────────────────

    /**
     * The developer's own look at the server: the request a refresh makes,
     * timed, with the answer in a sentence - and applied, when it is a card.
     * English only; it is a tool, not a screen.
     */
    fun testServer() {
        // A mirror asks the phone, not the server: with the card on the phone
        // this watch has no session of its own to ask with.
        if (!_state.value.isTransferred) {
            _state.update { it.copy(serverTest = "Card is on the phone, so this watch asks the phone rather than the server. Asked it for a fresh card now; the code page shows the answer.") }
            viewModelScope.launch { link.requestSnapshotNow() }
            return
        }
        _state.update { it.copy(serverTest = "Testing…") }
        viewModelScope.launch {
            val started = System.currentTimeMillis()
            fun elapsed() = System.currentTimeMillis() - started
            val credentials = store.readCredentials()
            val text = if (credentials == null) {
                "No credentials on this watch although the card is here: the hand-off did not carry them. Return the card and hand it over again."
            } else try {
                val result = makeWatchClient(credentials).reloadSnapshot()
                val snapshot = result.snapshot
                if (snapshot != null) {
                    store.writeSnapshot(SnapshotCodec.encode(snapshot))
                    apply(snapshot, SnapshotSource.API)
                    "OK in ${elapsed()} ms · card ${snapshot.card.displayNumber ?: "?"} · ${snapshot.card.status}"
                } else {
                    // The reason, not the object: an instant refusal is the
                    // client finding no usable session, a different problem
                    // from the server saying no.
                    "Refused after ${elapsed()} ms: ${result.failureReason?.name ?: "unknown"} · ${result.failureMessage ?: "no message"}" +
                        if (result.requiresSignIn) " — no session on this watch. Return the card and hand it over again; the hand-off now carries one." else ""
                }
            } catch (e: Exception) {
                "Failed after ${elapsed()} ms: ${e.message ?: e}"
            }
            _state.update { it.copy(serverTest = text) }
        }
    }

    private suspend fun refreshFromApi() {
        val credentials = store.readCredentials() ?: return
        val client = makeWatchClient(credentials)
        val result = client.reloadSnapshot()
        val snapshot = result.snapshot ?: return
        store.writeSnapshot(SnapshotCodec.encode(snapshot))
        apply(snapshot, SnapshotSource.API)
        WatchReceiver(app).publishFace()
    }

    /**
     * The lease, re-read from disk: the listener service renews it when the
     * phone's attestation lands, and it expires on its own, so the model
     * never caches a verdict.
     */
    private fun readLease(): Pair<Boolean, Long?> {
        if (!_state.value.isTransferred) return true to null
        val verifiedAt = store.readLastVerifiedAt()
        val valid = WatchLease.isValid(verifiedAt, System.currentTimeMillis()) && !store.readDrift()
        return valid to verifiedAt?.let(WatchLease::expiresAtMillis)
    }

    private fun makeWatchClient(credentialsJson: String): OpenMultisportClient {
        // The region the phone sent with the transfer, not a hardcoded one.
        val endpoints = MultisportEndpoints.forCountry(store.readRegion())
        val provider = MultisportProvider(
            endpoints = endpoints,
            api = ApiClient(
                baseUrl = endpoints.baseUrl,
                userAgent = endpoints.userAgent,
                staticHeaders = endpoints.staticHeaders,
            ),
            clock = SystemClock,
        )
        return OpenMultisportClient(
            provider = provider,
            secureStore = WatchFileStore(app, credentialsJson),
            clock = SystemClock,
            // The watch never mints an install id of its own: it renders the
            // credential the phone hands it.
            identityMode = DeviceIdentityMode.COPY,
            deviceInfo = DeviceInfo(
                phoneName = Build.MODEL ?: "Wear OS",
                osVersionNumber = Build.VERSION.RELEASE ?: Build.VERSION.SDK_INT.toString(),
                phoneBrand = Build.MANUFACTURER ?: "Android",
                phoneModel = Build.MODEL ?: "Wear OS",
            ),
        )
    }

    // ── The card ──────────────────────────────────────────────────────

    private fun apply(snapshot: CardSnapshot, source: SnapshotSource) {
        _state.update { it.copy(snapshot = snapshot) }
        reconcileDeviceBinding(snapshot, source)
        recompute()
        startTicking()
    }

    /**
     * Compares only while transferred. In mirror mode the phone is the
     * authority - if it re-registers the card, the id it sends *is* the right
     * one. Independent, there is nobody to defer to, so a changed id means
     * the card has moved on without this watch.
     */
    private fun reconcileDeviceBinding(snapshot: CardSnapshot, source: SnapshotSource) {
        val current = (snapshot.credential as? CheckInCredential.Multisport)?.installationId ?: return
        if (source == SnapshotSource.PHONE) {
            store.writeCardDeviceId(current)
            _state.update { it.copy(isCardElsewhere = false) }
            return
        }
        val held = store.readCardDeviceId()
        if (!_state.value.isTransferred || held == null) {
            store.writeCardDeviceId(current)
            _state.update { it.copy(isCardElsewhere = false) }
            return
        }
        val elsewhere = !held.equals(current, ignoreCase = true)
        // This watch's own check against the server is a verification in its
        // own right: a match renews the lease, a mismatch is the drift the
        // lease exists to catch.
        if (source == SnapshotSource.API) {
            if (!elsewhere) store.writeLastVerifiedAt(System.currentTimeMillis())
            store.writeDrift(elsewhere)
        }
        _state.update { it.copy(isCardElsewhere = elsewhere || store.readDrift()) }
    }

    /** Recomputes the displayed code from the clock. No network, no I/O. */
    private fun recompute() {
        val snapshot = _state.value.snapshot ?: return
        val now = System.currentTimeMillis()
        val (leaseValid, leaseExpiresAt) = readLease()
        _state.update {
            it.copy(
                code = CheckInCodeEngine.render(snapshot.credential, now, serverTime = false),
                nextCodeRefreshAtMillis = now + it.codeRefreshIntervalMillis,
                isLeaseValid = leaseValid,
                leaseExpiresAtMillis = leaseExpiresAt,
            )
        }
    }

    private fun startTicking() {
        ticker?.cancel()
        ticker = viewModelScope.launch {
            while (isActive) {
                delay(_state.value.codeRefreshIntervalMillis)
                recompute()
            }
        }
    }

    // ── Presence ──────────────────────────────────────────────────────

    private fun onReachability(connected: Boolean) {
        isPhoneConnected = connected
        updatePresence()
    }

    /**
     * Moves the presence state, never straight from present to away.
     * Reachable is believed at once; unreachable is put on probation and only
     * becomes away if it is still true when the grace expires. Already away
     * stays there, so waking next to no phone does not flash the code.
     */
    private fun updatePresence() {
        if (isPhoneConnected) {
            graceJob?.cancel()
            graceJob = null
            setPresence(PhonePresence.PRESENT)
            return
        }
        if (_state.value.phonePresence == PhonePresence.AWAY) return
        if (graceJob?.isActive == true) return
        setPresence(PhonePresence.CHECKING)
        graceJob = viewModelScope.launch {
            delay(REACHABILITY_GRACE_MILLIS)
            graceJob = null
            if (!link.isPhoneConnected()) setPresence(PhonePresence.AWAY)
        }
    }

    /**
     * Re-decides the phone's presence on waking rather than carrying the last
     * verdict onto the screen: the phone may well be back. While it checks,
     * the spinner stands in - immediately if we last knew the phone was gone.
     */
    private fun resumePresence() {
        viewModelScope.launch {
            val connected = link.isPhoneConnected()
            isPhoneConnected = connected
            if (connected) {
                setPresence(PhonePresence.PRESENT)
                return@launch
            }
            val wasAway = _state.value.phonePresence == PhonePresence.AWAY
            graceJob?.cancel()
            graceJob = null
            _state.update { it.copy(phonePresence = PhonePresence.CHECKING) }
            if (wasAway) {
                spinnerJob?.cancel()
                spinnerJob = null
                _state.update { it.copy(isPhoneUncertain = true) }
            }
            updatePresence()
        }
    }

    /** Moves the state and arms or cancels the spinner with it, so the two cannot drift apart. */
    private fun setPresence(next: PhonePresence) {
        _state.update { it.copy(phonePresence = next) }
        if (next != PhonePresence.CHECKING) {
            spinnerJob?.cancel()
            spinnerJob = null
            _state.update { it.copy(isPhoneUncertain = false) }
            return
        }
        if (spinnerJob?.isActive == true || _state.value.isPhoneUncertain) return
        spinnerJob = viewModelScope.launch {
            delay(SPINNER_DELAY_MILLIS)
            spinnerJob = null
            if (_state.value.phonePresence == PhonePresence.CHECKING) {
                _state.update { it.copy(isPhoneUncertain = true) }
            }
        }
    }
}
