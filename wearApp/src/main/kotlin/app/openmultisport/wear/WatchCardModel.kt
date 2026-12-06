package app.openmultisport.wear

import android.app.Application
import android.graphics.Bitmap
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import app.openmultisport.core.code.CheckInCodeEngine
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.RenderedCode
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
 * The watch is a mirror of the phone: it shows the card the phone last sent
 * and draws the code from its own clock, with or without the phone nearby.
 * It never talks to the API. Revoked (the card went to another device, or is
 * not set up), it keeps the card but refuses to draw a code.
 */
class WatchCardModel(application: Application) : AndroidViewModel(application) {

    enum class Unavailable {
        SIGNED_OUT, REVOKED_ELSEWHERE, REVOKED_NOT_SET_UP, REVOKED, PHOTO_REJECTED, PHOTO_PENDING,
    }

    enum class PhotoWarning { REJECTED, PENDING }

    data class UiState(
        val snapshot: CardSnapshot? = null,
        val code: RenderedCode? = null,
        val avatar: Bitmap? = null,
        val cardArt: Bitmap? = null,
        val flags: WearStore.Flags = WearStore.Flags(),
        val isRefreshing: Boolean = false,
        val nextCodeRefreshAtMillis: Long? = null,
    ) {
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
                is CheckInCredential.MaxFitness -> true
                is CheckInCredential.Rotating -> credential.periodSeconds <= 2
                else -> false
            }

        val codeRefreshIntervalMillis: Long get() = if (isLiveCode) LIVE_CODE_INTERVAL_MILLIS else 1_000L

        /**
         * Whether the code may be shown here at all - the one gate. Whether
         * the phone is nearby is deliberately not part of it: the point of
         * the watch is a phone left in a locker. A freshness rule (say, the
         * phone has confirmed the card within some days) belongs here.
         */
        val canShowCode: Boolean
            get() {
                if (isRevoked) return false
                if (isSignedOut) return false
                // Stricter than the phone, deliberately: a wrist at a turnstile
                // has no face to show and nothing to argue with.
                if (isPhotoUnvalidated) return false
                return true
            }

        /** Red for the states needing action; yellow for the ones that resolve on their own. */
        val unavailableIsSerious: Boolean get() = isRevoked || isPhotoRejected || isSignedOut

        val holderName: String? get() = snapshot?.card?.holderName ?: snapshot?.member?.displayName

        val unavailable: Unavailable
            get() = when {
                isSignedOut -> Unavailable.SIGNED_OUT
                isRevoked -> when {
                    flags.cardElsewhere -> Unavailable.REVOKED_ELSEWHERE
                    flags.notSetUp -> Unavailable.REVOKED_NOT_SET_UP
                    else -> Unavailable.REVOKED
                }
                isPhotoRejected -> Unavailable.PHOTO_REJECTED
                else -> Unavailable.PHOTO_PENDING
            }

        /** What to say about the photo under the profile, or null when the banner over the code already says it. */
        val photoWarning: PhotoWarning?
            get() {
                if (isPhotoUnvalidated && !isRevoked) return null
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

    init {
        // 1.2 could hand the card to this watch, with the member's sign-in.
        // Nothing reads those files any more; they go.
        store.dropLegacyIndependence()
        _state.update { it.copy(flags = store.readFlags(), avatar = store.readAvatar(), cardArt = store.readCardArt()) }
        store.readSnapshot()?.let(::apply)
        viewModelScope.launch { WearState.revision.drop(1).collect { reloadFromStore() } }
    }

    /**
     * Called when the app comes to the front. A code derived from the clock is
     * stale the moment the app stops recomputing it, so waking redraws at
     * once; custody can have changed while the app was suspended, so it is
     * re-read; and every activation is a check-in worth recording.
     */
    fun resume() {
        syncCustody()
        recompute()
        startTicking()
        checkIn()
    }

    /** Nothing worth drawing while the screen is off. */
    fun suspend() {
        ticker?.cancel()
        ticker = null
    }

    fun acknowledgeRevoke() {
        val flags = store.readFlags().copy(acknowledged = true)
        store.writeFlags(flags)
        _state.update { it.copy(flags = flags) }
    }

    fun refresh() {
        val startedAt = System.currentTimeMillis()
        _state.update { it.copy(isRefreshing = true) }
        viewModelScope.launch {
            if (link.isPhoneConnected()) link.requestSnapshotNow()
            publishState(wantsSnapshot = true)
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
        if (snapshot != null) apply(snapshot)
    }

    /** Pulls every custody flag from the store at once; the only place custody comes from after init. */
    private fun syncCustody() {
        val flags = store.readFlags()
        _state.update { it.copy(flags = flags) }
        if (flags.signedOut) {
            // Nothing survives a sign-out. The receiver has already deleted the
            // files; this drops what is still in memory.
            _state.update { it.copy(snapshot = null, code = null, avatar = null, cardArt = null) }
        }
        // Revoked keeps the card: `canShowCode` refuses to draw one, and
        // keeping the photo and number means the screen can explain itself
        // instead of going blank.
    }

    /**
     * Tells the phone the watch is alive and what it believes, and asks for
     * a fresh card. The phone shows when its watch last checked in.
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
            val wants = !flags.signedOut && !flags.revoked
            publishState(wantsSnapshot = wants)
            if (link.isPhoneConnected()) {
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
            else -> CardLocation.PHONE.name
        }
        link.publishState(custody, store.readCustodyStamp(), wantsSnapshot)
    }

    // ── The card ──────────────────────────────────────────────────────

    private fun apply(snapshot: CardSnapshot) {
        _state.update { it.copy(snapshot = snapshot) }
        recompute()
        startTicking()
    }

    /** Recomputes the displayed code from the clock. No network, no I/O. */
    private fun recompute() {
        val snapshot = _state.value.snapshot ?: return
        val now = System.currentTimeMillis()
        _state.update {
            it.copy(
                code = CheckInCodeEngine.render(snapshot.credential, now, serverTime = false),
                nextCodeRefreshAtMillis = now + it.codeRefreshIntervalMillis,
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
}
