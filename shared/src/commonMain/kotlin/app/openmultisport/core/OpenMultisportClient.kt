package app.openmultisport.core

import app.openmultisport.core.code.CheckInCodeEngine
import app.openmultisport.core.model.ActionResult
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.model.Outcome
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.SnapshotResult
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.core.provider.ProviderException
import app.openmultisport.core.provider.SignInRequest
import app.openmultisport.core.provider.SportsProvider
import app.openmultisport.core.store.SecureStore
import app.openmultisport.core.store.StoreKeys
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.serialization.json.Json

/**
 * The API the phone and watch apps talk to.
 *
 * Everything crossing into Swift or Compose goes through here, and every method
 * returns an [Outcome] rather than throwing, so a backend that has changed
 * shape shows up as a message on screen instead of a crash.
 */
class OpenMultisportClient(
    private val provider: SportsProvider,
    private val secureStore: SecureStore,
    private val clock: Clock = SystemClock,
) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val mutex = Mutex()

    val providerId: String get() = provider.id
    val providerName: String get() = provider.displayName

    /** True when the watch can render a code with the phone out of range. */
    val supportsOfflineCode: Boolean get() = provider.capabilities.offlineCode

    val isSignedIn: Boolean get() = readSession() != null

    // ------------------------------------------------------------------ auth
    suspend fun signIn(identifier: String, secret: String, deviceId: String? = null): Outcome<Unit> =
        guard {
            val session = provider.signIn(SignInRequest(identifier, secret, deviceId))
            writeSession(session)
            Outcome.Success(Unit)
        }

    suspend fun signOut() {
        readSession()?.let { session -> runCatchingCancellable { provider.signOut(session) } }
        secureStore.delete(StoreKeys.SESSION)
        secureStore.delete(StoreKeys.SNAPSHOT)
    }

    // -------------------------------------------------------------- snapshot
    /** The last snapshot written to storage, if any. Never hits the network. */
    fun cachedSnapshot(): CardSnapshot? =
        secureStore.read(StoreKeys.SNAPSHOT)?.let { SnapshotCodec.decode(it) }

    /**
     * Fetches a fresh snapshot and caches it.
     *
     * Visits and usage are best-effort: a provider that cannot supply them, or
     * a call that fails, still yields a snapshot with a working code, because
     * showing the code is the thing the app exists for.
     */
    suspend fun refreshSnapshot(visitCount: Int = 10): Outcome<CardSnapshot> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(
            FailureReason.AUTH_REQUIRED,
            "Not signed in",
        )

        val card = provider.loadCard(session)
        val credential = provider.loadCredential(session)
        val member = runCatchingCancellable { provider.loadMember(session) }.getOrNull()
        val usage = if (provider.capabilities.usageSummary) {
            runCatchingCancellable { provider.loadUsage(session) }.getOrNull()
        } else null
        val visits = if (provider.capabilities.visitHistory) {
            runCatchingCancellable { provider.loadVisits(session, 0, visitCount) }.getOrDefault(emptyList())
        } else emptyList()

        val snapshot = CardSnapshot(
            generatedAtMillis = clock.nowMillis(),
            member = member,
            card = card,
            credential = credential,
            usage = usage,
            recentVisits = visits,
        )
        secureStore.write(StoreKeys.SNAPSHOT, SnapshotCodec.encode(snapshot))
        Outcome.Success(snapshot)
    }

    /** Cached snapshot if it is fresh enough, otherwise a refresh. */
    suspend fun snapshot(maxAgeMillis: Long = 5 * 60_000): Outcome<CardSnapshot> {
        val cached = cachedSnapshot()
        if (cached != null && cached.ageMillis(clock.nowMillis()) < maxAgeMillis &&
            !CheckInCodeEngine.needsRefresh(cached.credential, clock.nowMillis())
        ) {
            return Outcome.Success(cached)
        }
        val refreshed = refreshSnapshot()
        // A failed refresh with usable cached data is not a failure to the user.
        return if (refreshed is Outcome.Failure && cached != null && refreshed.reason == FailureReason.NETWORK) {
            Outcome.Success(cached)
        } else {
            refreshed
        }
    }

    // ------------------------------------------------- UI-facing (no generics)
    /** [signIn] without the generic wrapper - see [ActionResult]. */
    suspend fun authenticate(identifier: String, secret: String, deviceId: String? = null): ActionResult =
        ActionResult.from(signIn(identifier, secret, deviceId))

    /** [snapshot] without the generic wrapper - see [SnapshotResult]. */
    suspend fun loadSnapshot(maxAgeMillis: Long = 5 * 60_000): SnapshotResult =
        SnapshotResult.from(snapshot(maxAgeMillis))

    /** [refreshSnapshot] without the generic wrapper. */
    suspend fun reloadSnapshot(): SnapshotResult =
        SnapshotResult.from(refreshSnapshot())

    // ------------------------------------------------------------------ code
    /** Resolves the snapshot's credential against now. Pure; safe to call every second. */
    fun renderCode(snapshot: CardSnapshot): RenderedCode =
        CheckInCodeEngine.render(snapshot.credential, clock.nowMillis())

    fun needsCodeRefresh(snapshot: CardSnapshot): Boolean =
        CheckInCodeEngine.needsRefresh(snapshot.credential, clock.nowMillis())

    /** The exact bytes handed to the watch. See docs/WATCH.md. */
    fun watchPayload(snapshot: CardSnapshot): String = SnapshotCodec.encode(snapshot)

    // --------------------------------------------------------------- private
    private fun readSession(): Session? =
        secureStore.read(StoreKeys.SESSION)?.let {
            runCatching { json.decodeFromString(Session.serializer(), it) }.getOrNull()
        }

    private fun writeSession(session: Session) {
        secureStore.write(StoreKeys.SESSION, json.encodeToString(Session.serializer(), session))
    }

    private suspend fun validSession(): Session? = mutex.withLock {
        val session = readSession() ?: return null
        if (!session.isExpired(clock.nowMillis()) || !provider.capabilities.sessionRefresh) {
            return session
        }
        val refreshed = runCatchingCancellable { provider.refreshSession(session) }.getOrNull() ?: return session
        writeSession(refreshed)
        refreshed
    }

    private inline fun <T> guard(block: () -> Outcome<T>): Outcome<T> = try {
        block()
    } catch (cancellation: CancellationException) {
        throw cancellation
    } catch (failure: ProviderException) {
        Outcome.Failure(failure.reason, failure.message ?: failure.reason.name)
    } catch (failure: Throwable) {
        Outcome.Failure(FailureReason.UNKNOWN, failure.message ?: "unexpected failure")
    }
}
