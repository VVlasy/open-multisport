package app.openmultisport.android

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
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

    private val client = CoreEnvironment.createClient(application)
    private val wearSync = WearSync(application)

    private val _snapshot = MutableStateFlow<CardSnapshot?>(null)
    val snapshot: StateFlow<CardSnapshot?> = _snapshot.asStateFlow()

    private val _code = MutableStateFlow<RenderedCode?>(null)
    val code: StateFlow<RenderedCode?> = _code.asStateFlow()

    private val _status = MutableStateFlow<Status>(Status.Idle)
    val status: StateFlow<Status> = _status.asStateFlow()

    val isSignedIn: Boolean get() = client.isSignedIn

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
            val result = client.authenticate(identifier, secret)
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
            client.signOut()
            _snapshot.value = null
            _code.value = null
            _status.value = Status.NeedsSignIn
        }
    }

    fun syncToWatch() {
        _snapshot.value?.let { wearSync.send(it) }
    }

    private fun apply(snapshot: CardSnapshot) {
        _snapshot.value = snapshot
        _code.value = client.renderCode(snapshot)
        _status.value = Status.Ready
        // Every fresh snapshot goes straight to the watch.
        wearSync.send(snapshot)
    }
}
