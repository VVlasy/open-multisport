package app.openmultisport.android

import android.app.Application
import android.graphics.Bitmap
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.model.CardSetupOutcome
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.RenderedCode
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Phone-side state.
 *
 * The snapshot and the rendered code are kept apart on purpose: the snapshot
 * changes when the network says so, the code changes with the clock alone.
 */
class CardViewModel(application: Application) : AndroidViewModel(application) {

    sealed interface Status {
        data object Idle : Status
        data object Loading : Status
        data object Ready : Status
        data object NeedsSignIn : Status
        data class Offline(val message: String) : Status
        data class Failed(val message: String) : Status
    }

    private val app: Application get() = getApplication()

    private var client: OpenMultisportClient = CoreEnvironment.createClient(application)
    private val wearSync = WearSync(application)

    private val _snapshot = MutableStateFlow<CardSnapshot?>(null)
    val snapshot: StateFlow<CardSnapshot?> = _snapshot.asStateFlow()

    private val _code = MutableStateFlow<RenderedCode?>(null)
    val code: StateFlow<RenderedCode?> = _code.asStateFlow()

    private val _status = MutableStateFlow<Status>(Status.Idle)
    val status: StateFlow<Status> = _status.asStateFlow()

    /**
     * Whether this device has a card to show, and if not, why.
     *
     * Recomputed on every snapshot rather than read straight off the client, so
     * Compose is told when it changes.
     */
    private val _setupState = MutableStateFlow(SetupState.UNKNOWN)
    val setupState: StateFlow<SetupState> = _setupState.asStateFlow()

    enum class SetupState {
        /** No snapshot yet, so nothing to say. */
        UNKNOWN,

        /** The card is registered to this device and the code is real. */
        HELD,

        /** Registered to a different device: this phone and its watch stay dark. */
        ELSEWHERE,

        /** Not virtualised on any device yet. */
        NOWHERE,
    }

    val providerId: String get() = client.providerId

    val isSignedIn: Boolean get() = client.isSignedIn

    /** The member the stored face belongs to. Null until a card has loaded. */
    val accountId: String? get() = _snapshot.value?.member?.id ?: _snapshot.value?.card?.id

    /** The id this install would claim the card with. */
    val installationId: String get() = CoreEnvironment.deviceId(app)

    init {
        client.cachedSnapshot()?.let(::apply)
        viewModelScope.launch {
            // Recomputing the code costs an HMAC; once a second is nothing.
            while (isActive) {
                _snapshot.value?.let { _code.value = client.renderCode(it) }
                delay(1_000)
            }
        }
    }

    fun load(forceRefresh: Boolean = false) {
        viewModelScope.launch {
            if (!client.isSignedIn) {
                _status.value = Status.NeedsSignIn
                return@launch
            }
            if (_snapshot.value == null) _status.value = Status.Loading

            val result = if (forceRefresh) client.reloadSnapshot() else client.loadSnapshot()
            val fresh = result.snapshot
            when {
                fresh != null -> apply(fresh)
                result.requiresSignIn -> _status.value = Status.NeedsSignIn
                result.isOffline && _snapshot.value != null ->
                    _status.value = Status.Offline(result.failureMessage ?: "No connection")
                else -> _status.value = Status.Failed(result.failureMessage ?: "Could not load your card")
            }
        }
    }

    fun signIn(identifier: String, secret: String, onError: (String) -> Unit) {
        viewModelScope.launch {
            _status.value = Status.Loading
            val result = client.authenticate(identifier, secret, installationId)
            if (result.isSuccess) {
                load(forceRefresh = true)
            } else {
                _status.value = Status.NeedsSignIn
                onError(result.failureMessage ?: "Sign in failed")
            }
        }
    }

    fun signOut() {
        viewModelScope.launch {
            val provider = client.providerId
            // The watch first: its copy works offline, so it has to be dropped
            // whether or not the provider sign-out succeeds. Leaving a usable
            // card on a wrist after the account is signed out on the phone is
            // the one thing the custody rules exist to prevent.
            wearSync.revoke()
            client.signOut()
            // Match the official app: a signed-out install keeps no device
            // identity and no face.
            CoreEnvironment.clearDeviceId(app)
            AvatarStore.delete(app, provider)
            _snapshot.value = null
            _code.value = null
            _setupState.value = SetupState.UNKNOWN
            _status.value = Status.NeedsSignIn
        }
    }

    /**
     * Switches which device id a login claims, and forgets the old binding.
     *
     * The binding records an id whose meaning depends on the mode: in generate
     * mode it is *this* install, in copy mode it is the registered one. Carried
     * across a switch it can never match again, and the card would stay blocked
     * for good.
     */
    fun setLoginDeviceMode(mode: LoginDeviceMode) {
        client.clearDeviceBinding()
        CoreEnvironment.setLoginDeviceMode(app, mode)
        rebuildClient()
    }

    /** Rebuilds the client after a settings change and reloads through it. */
    fun rebuildClient() {
        client = CoreEnvironment.createClient(app)
        _snapshot.value = null
        _code.value = null
        _setupState.value = SetupState.UNKNOWN
        client.cachedSnapshot()?.let(::apply)
        load()
    }

    fun syncToWatch() {
        _snapshot.value?.let { wearSync.send(it) }
    }

    // ── Card setup ────────────────────────────────────────────────────

    suspend fun requestSmsCode(phoneNumber: String, privacy: Boolean, marketing: Boolean): String =
        client.setupRequestSms(phoneNumber, privacy, marketing)

    suspend fun confirmSmsCode(phoneNumber: String, code: Int): String =
        client.setupConfirmSms(phoneNumber, code, installationId)

    /** The photo record then the card move, in the order the core defines. */
    suspend fun finishSetup(photo: Bitmap?): CardSetupOutcome {
        val outcome = client.finishCardSetup(installationId, photo != null)
        if (outcome.isSuccess) {
            if (photo != null && outcome.photoStatus == "OK") {
                AvatarStore.save(app, photo, client.providerId, accountId)
            }
            load(forceRefresh = true)
        }
        return outcome
    }

    suspend fun submitPhotoChange(photo: Bitmap): String {
        val result = client.fetchSubmitPhotoChange()
        if (result == "OK") {
            AvatarStore.save(app, photo, client.providerId, accountId)
            _snapshot.value?.let { apply(client.markPhotoPending(it)) }
            load(forceRefresh = true)
        }
        return result
    }

    suspend fun photoChangeLimit(): String = client.fetchPhotoChangeLimit()

    private fun apply(snapshot: CardSnapshot) {
        // Settle the device binding before anything reads it, so a card that
        // now lives elsewhere blocks the code instead of showing a stale one.
        client.reconcileDeviceBinding(snapshot)
        val was = _setupState.value
        val now = when {
            client.cardNeedsSetup(snapshot) -> SetupState.NOWHERE
            client.isDeviceSuperseded -> SetupState.ELSEWHERE
            else -> SetupState.HELD
        }
        _setupState.value = now

        _snapshot.value = snapshot
        _code.value = client.renderCode(snapshot)
        _status.value = Status.Ready

        // A snapshot this device cannot draw a code from is not one to put on a
        // wrist either - the pair shares one registration. And a watch that was
        // sent a card before it moved must be told, or it goes on showing a code
        // that is no longer this account's. Only on the way out, though: a
        // revoke on every refresh would be Data Layer traffic every five
        // minutes saying nothing new. On a change, including the first read of
        // a cold start - which is exactly when a watch may be holding a card
        // that moved while the phone app was closed.
        when {
            now == SetupState.HELD -> wearSync.send(snapshot)
            was != now -> wearSync.revoke()
        }
    }
}
