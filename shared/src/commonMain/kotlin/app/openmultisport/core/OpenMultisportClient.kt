package app.openmultisport.core

import app.openmultisport.core.code.CheckInCodeEngine
import app.openmultisport.core.model.ActionResult
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSetupOutcome
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardTransferState
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceBinding
import app.openmultisport.core.model.DeviceBindingChange
import app.openmultisport.core.model.AssignAccessResult
import app.openmultisport.core.model.DeviceInfo
import app.openmultisport.core.model.DeviceInstallationInfo
import app.openmultisport.core.model.DeviceRegistrationInfo
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.SmsCodeResult
import app.openmultisport.core.model.SmsConfirmResult
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.model.Notification
import app.openmultisport.core.model.PhotoChangeLimitStatus
import app.openmultisport.core.model.PhotoChangeResult
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.NotificationConsents
import app.openmultisport.core.model.NotificationsResult
import app.openmultisport.core.model.Outcome
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.SnapshotResult
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.core.model.StoredCredentials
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
    /**
     * This device's own install id, set only in "generate new device id" mode.
     * When non-null, the card is active here only while the registered device is
     * exactly this id; otherwise the card screen prompts for setup. When null
     * ("copy" mode) the client impersonates whatever device is registered.
     */
    private val localInstallationId: String? = null,
    /**
     * What the SMS registration calls tell the server about this phone. Each
     * platform supplies its own; the default is only a placeholder, and an
     * Android build that used it would announce itself as an iPhone.
     */
    private val deviceInfo: DeviceInfo = DeviceInfo(),
) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val mutex = Mutex()

    /**
     * Server clock minus device clock, in millis, or null if unknown.
     *
     * A time-derived code (MultiSport's) must agree with the server on which
     * second it is. This offset is measured once per refresh from the
     * provider's server-time endpoint and added to the device clock when the
     * code is rendered, so a phone whose clock is off still produces a code the
     * reader accepts. The watch, with no network, simply renders from its own
     * clock - which is the offline case the code tolerates by design.
     */
    private var serverTimeOffsetMillis: Long? = null

    val providerId: String get() = provider.id
    val providerName: String get() = provider.displayName

    /** True when the watch can render a code with the phone out of range. */
    val supportsOfflineCode: Boolean get() = provider.capabilities.offlineCode

    /**
     * Signed in if there is a session, or credentials to make one. The latter
     * keeps the card on screen after the hour-long token lapses rather than
     * bouncing to sign-in, since the next load renews it silently.
     */
    val isSignedIn: Boolean get() = readSession() != null || readCredentials() != null

    // ------------------------------------------------------------------ auth
    suspend fun signIn(identifier: String, secret: String, deviceId: String? = null): Outcome<Unit> =
        guard {
            val session = provider.signIn(SignInRequest(identifier, secret, deviceId))
            writeSession(session)
            // Straight after the token, which is where the official app makes
            // it: a capture of both apps side by side has this as the very next
            // request. Read-only, and its answer is the one this app derives
            // for itself from the card - asking is how the account's device
            // list learns this install exists at all, which is the part we
            // cannot see from outside. Best-effort: a login must not fail
            // because a diagnostic did.
            runCatchingCancellable {
                provider.checkMatchingDevice(session, localInstallationId, deviceInfo)
            }
            // A fresh custody baseline, stamped now. Sign-out wiped the
            // transfer state, and a wiped state answers custody questions with
            // stamp zero - which every watch that has ever heard a custody
            // instruction (stamped with wall-clock time) rightly ignores. The
            // wrist then stays "signed out" for as long as nothing else moves
            // custody, which in copy mode is forever. Signing in is itself the
            // custody event: the card is on this phone, as of now.
            writeTransferState(
                CardTransferState(
                    location = CardLocation.PHONE,
                    custodyChangedAtMillis = clock.nowMillis(),
                ),
            )
            // Providers that cannot refresh a session can only renew it by
            // signing in again, so the credentials have to be kept for that.
            if (!provider.capabilities.sessionRefresh) {
                secureStore.write(
                    StoreKeys.CREDENTIALS,
                    json.encodeToString(
                        StoredCredentials.serializer(),
                        StoredCredentials(identifier, secret, deviceId),
                    ),
                )
            }
            Outcome.Success(Unit)
        }

    suspend fun signOut() {
        readSession()?.let { session -> runCatchingCancellable { provider.signOut(session) } }
        secureStore.delete(StoreKeys.SESSION)
        secureStore.delete(StoreKeys.SNAPSHOT)
        secureStore.delete(StoreKeys.CREDENTIALS)
        secureStore.delete(StoreKeys.DEVICE_BINDING)
        // Custody goes with the identity. A signed-out install holds no card,
        // so a REVOKED or WATCH state left behind here outlives the thing it
        // described - and the next sign-in reads it as news about a watch that
        // never had this card.
        secureStore.delete(StoreKeys.TRANSFER_STATE)
        secureStore.delete(StoreKeys.SETUP_PHONE)
        secureStore.delete(StoreKeys.WATCH_CONTACT)
    }

    // -------------------------------------------------------------- snapshot
    /**
     * The last snapshot written to storage, if any, read through the photo
     * status override. Never hits the network.
     */
    fun cachedSnapshot(): CardSnapshot? = storedSnapshot()?.let(::withPhotoOverride)

    /** The snapshot exactly as stored - the server's photo status, no override. */
    private fun storedSnapshot(): CardSnapshot? =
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

        // Align the code's clock with the server's, once per refresh.
        val serverMillis = runCatchingCancellable { provider.serverTimeMillis() }.getOrNull()
        serverTimeOffsetMillis = serverMillis?.let { it - clock.nowMillis() }

        val snapshot = snapshotWithReauth(session, visitCount)
        // Re-checked at the write, not only at the start: a sign-out landing
        // while the snapshot was being built deletes the session and the old
        // snapshot, and writing the fresh one back would leave card material
        // in the Keychain of a signed-out install.
        if (secureStore.read(StoreKeys.SESSION) == null) {
            return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Signed out during refresh")
        }
        secureStore.write(StoreKeys.SNAPSHOT, SnapshotCodec.encode(snapshot))
        Outcome.Success(withPhotoOverride(snapshot))
    }

    /** Builds the snapshot, retrying once from stored credentials on a 401. */
    private suspend fun snapshotWithReauth(session: Session, visitCount: Int): CardSnapshot =
        try {
            buildSnapshot(session, visitCount)
        } catch (failure: ProviderException) {
            if (failure.reason != FailureReason.AUTH_REQUIRED) throw failure
            val credentials = readCredentials() ?: throw failure
            val renewed = provider.signIn(
                SignInRequest(credentials.identifier, credentials.secret, credentials.deviceId),
            )
            writeSession(renewed)
            buildSnapshot(renewed, visitCount)
        }

    private suspend fun buildSnapshot(session: Session, visitCount: Int): CardSnapshot {
        val card = provider.loadCard(session)
        val credential = provider.loadCredential(session)
        val member = runCatchingCancellable { provider.loadMember(session) }.getOrNull()
        val usage = if (provider.capabilities.usageSummary) {
            runCatchingCancellable { provider.loadUsage(session) }.getOrNull()
        } else null
        val visits = if (provider.capabilities.visitHistory) {
            runCatchingCancellable { provider.loadVisits(session, 0, visitCount) }.getOrDefault(emptyList())
        } else emptyList()
        val photoStatus = runCatchingCancellable { provider.loadPhotoVerificationStatus(session) }.getOrNull()

        return CardSnapshot(
            generatedAtMillis = clock.nowMillis(),
            member = member,
            card = card,
            credential = credential,
            usage = usage,
            recentVisits = visits,
            photoVerificationStatus = photoStatus,
        )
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

    // ---------------------------------------------------------- photo change
    suspend fun checkPhotoChangeLimit(): Outcome<PhotoChangeLimitStatus> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.checkPhotoChangeLimit(session))
    }

    /**
     * @param installationId the install the photo belongs to. Defaults to this
     * device's own id when it has one, which is what the official app sends;
     * in copy mode there is none and the provider falls back to the server's.
     */
    suspend fun submitPhotoChange(installationId: String? = localInstallationId): Outcome<PhotoChangeResult> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.submitPhotoChange(session, installationId))
    }

    suspend fun fetchPhotoChangeLimit(): String {
        return when (val result = checkPhotoChangeLimit()) {
            is Outcome.Success -> result.value.name
            is Outcome.Failure -> "${result.reason.name}: ${result.message}"
        }
    }

    /**
     * Locally flags the photo as awaiting verification and caches that.
     *
     * The official app commits the chosen photo and flips the card to
     * `Unverified` the moment the change is submitted, before any server round
     * trip - so the banner is right immediately and stays right offline.
     */
    fun markPhotoPending(snapshot: CardSnapshot): CardSnapshot {
        // Written from the stored copy, not the argument: what the caller
        // holds may carry the developer override, which must not be saved as
        // fact.
        val updated = (storedSnapshot() ?: snapshot)
            .copy(photoVerificationStatus = PhotoVerificationStatus.UNVERIFIED)
        secureStore.write(StoreKeys.SNAPSHOT, SnapshotCodec.encode(updated))
        return withPhotoOverride(updated)
    }

    /**
     * Re-reads the photo verification status, but only when it is one a visit
     * can resolve, and returns the snapshot when it changed.
     *
     * The official app arms this as the code screen appears with a notice
     * showing and fires it as the screen goes away - which is the moment just
     * after a reader has scanned the code, and exactly when the status can
     * legitimately flip to Verified. Without it the app sits on a stale
     * "verification required" until the snapshot ages out, which is how a card
     * that was accepted at the door goes on warning about itself.
     *
     * Cheap on purpose: one GET, and the cached snapshot patched in place
     * rather than a full refresh of a card that has not changed.
     */
    suspend fun refreshPhotoStatusIfUnresolved(): CardSnapshot? {
        // The server's own status decides whether there is anything to
        // resolve; an override on top changes what is shown, not what is asked.
        val cached = storedSnapshot() ?: return null
        val current = cached.photoVerificationStatus
        val unresolved = current == PhotoVerificationStatus.UNVERIFIED ||
            current == PhotoVerificationStatus.REJECTED ||
            current == PhotoVerificationStatus.REVERIFICATION
        if (!unresolved) return null

        val session = validSession() ?: return null
        val fresh = runCatchingCancellable {
            provider.loadPhotoVerificationStatus(session)
        }.getOrNull() ?: return null
        if (fresh == current) return null

        val updated = cached.copy(photoVerificationStatus = fresh)
        secureStore.write(StoreKeys.SNAPSHOT, SnapshotCodec.encode(updated))
        return withPhotoOverride(updated)
    }

    // ------------------------------------------------- photo status override
    /**
     * The developer override of the photo verification status, or null when
     * the server's answer stands. A setting rather than account data: it
     * survives sign-out like the login mode does.
     */
    val photoStatusOverride: PhotoVerificationStatus?
        get() = secureStore.read(StoreKeys.PHOTO_STATUS_OVERRIDE)
            ?.let { stored -> PhotoVerificationStatus.entries.firstOrNull { it.name == stored } }

    /** [photoStatusOverride] by enum name, for Swift. */
    val photoStatusOverrideName: String? get() = photoStatusOverride?.name

    /**
     * Forces the photo status every consumer sees - the card screen's notice,
     * the setup and hand-off gates, the watch payload - whatever the server
     * says. Null lifts it.
     *
     * A lens over the snapshot, not a write into it: the stored snapshot keeps
     * the server's own answer and the override is applied on every read. So
     * lifting it shows the last real status at once, offline included, and a
     * refresh under the override cannot mistake the override for the truth.
     *
     * @return the cached snapshot as it now reads, for the caller to apply.
     */
    fun setPhotoStatusOverride(status: PhotoVerificationStatus?): CardSnapshot? {
        if (status == null) {
            secureStore.delete(StoreKeys.PHOTO_STATUS_OVERRIDE)
        } else {
            secureStore.write(StoreKeys.PHOTO_STATUS_OVERRIDE, status.name)
        }
        return cachedSnapshot()
    }

    /** [setPhotoStatusOverride] by enum name, for Swift; an unknown name lifts it. */
    fun setPhotoStatusOverrideNamed(name: String?): CardSnapshot? =
        setPhotoStatusOverride(
            name?.let { wanted -> PhotoVerificationStatus.entries.firstOrNull { it.name == wanted } },
        )

    private fun withPhotoOverride(snapshot: CardSnapshot): CardSnapshot {
        val override = photoStatusOverride ?: return snapshot
        return if (snapshot.photoVerificationStatus == override) snapshot
        else snapshot.copy(photoVerificationStatus = override)
    }

    // ---------------------------------------------------------- failed visits
    /**
     * Whether a reader has just refused this card, and why.
     *
     * Meant to be polled while the code is on screen - see
     * [FAILED_VISIT_POLL_MILLIS] - so it is quiet: null is the usual answer,
     * and a failure is reported, not thrown, like everything else here.
     */
    suspend fun checkFailedVisit(): Outcome<FailedVisit?> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.checkFailedVisit(session))
    }

    /**
     * Non-generic bridge for Swift and Compose: the refused visit, or null for
     * both "nothing to report" and "could not ask". A poll that fires every
     * few seconds has no use for the difference - the next one will tell.
     */
    suspend fun fetchFailedVisit(): FailedVisit? = checkFailedVisit().successOrNull

    suspend fun fetchSubmitPhotoChange(): String {
        return when (val result = submitPhotoChange()) {
            is Outcome.Success -> result.value.name
            is Outcome.Failure -> "${result.reason.name}: ${result.message}"
        }
    }

    // ------------------------------------------------- device registration (read-only)
    suspend fun checkMatchingDevice(): Outcome<DeviceRegistrationInfo?> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.checkMatchingDevice(session, localInstallationId, deviceInfo))
    }

    suspend fun currentInstallation(): Outcome<DeviceInstallationInfo?> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.currentInstallation(session))
    }

    suspend fun isSmsViaEmailAllowed(): Outcome<Boolean?> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.isSmsViaEmailAllowed(session))
    }

    // ── Card setup (MUTATING): the "generate new device id" flow ─────────
    // Swift-facing wrappers that return the status name; the UI switches on it.

    suspend fun setupRequestSms(phoneNumber: String, privacyAccepted: Boolean, marketingAccepted: Boolean): String {
        val outcome = guard {
            val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
            Outcome.Success(provider.requestSmsCode(session, phoneNumber, privacyAccepted, marketingAccepted, deviceInfo))
        }
        return when (outcome) {
            is Outcome.Success -> outcome.value.name
            is Outcome.Failure -> "${outcome.reason.name}: ${outcome.message}"
        }
    }

    suspend fun setupConfirmSms(phoneNumber: String, code: Int, installationId: String): String {
        val outcome = guard {
            val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
            Outcome.Success(provider.confirmSmsCode(session, phoneNumber, code, installationId, deviceInfo))
        }
        return when (outcome) {
            is Outcome.Success -> {
                // Recorded on confirmation rather than when the code was
                // requested: this is the point the server agreed the number is
                // the account's, so it is the point it is worth remembering.
                if (outcome.value == SmsConfirmResult.OK) {
                    secureStore.write(StoreKeys.SETUP_PHONE, phoneNumber)
                }
                outcome.value.name
            }
            is Outcome.Failure -> "${outcome.reason.name}: ${outcome.message}"
        }
    }

    /** The phone number this install's card setup was confirmed with, if any. */
    val setupPhoneNumber: String? get() = secureStore.read(StoreKeys.SETUP_PHONE)

    /**
     * The tail of card setup: the photo record, then the call that moves the
     * card. That order, because that is the order the official app uses.
     *
     * With [submitPhoto] the run is the app's exactly - and, like the app's, a
     * photo the server will not take stops the card moving. `AssignVirtualAccess`
     * has a single call site in the official assembly and it sits after the
     * early return on a failed `SubmitPhotoChange`, so a photo failure there
     * means no card move; reporting that is honest, and the caller can retry or
     * finish without a photo instead.
     *
     * Without [submitPhoto] the card moves on its own. That is ours, not the
     * app's - the app has no photo-free route to `AssignVirtualAccess` at all,
     * because it always captures a picture during setup. It exists so moving a
     * card between your own phones need not spend a verification slot.
     *
     * On success it forgets the old device binding, so the next snapshot adopts
     * this device, and flags a submitted photo as awaiting verification without
     * waiting for a refresh.
     */
    suspend fun finishCardSetup(installationId: String, submitPhoto: Boolean): CardSetupOutcome {
        var photoStatus: String? = null
        if (submitPhoto) {
            photoStatus = when (val outcome = submitPhotoChange(installationId)) {
                is Outcome.Success -> outcome.value.name
                is Outcome.Failure -> "${outcome.reason.name}: ${outcome.message}"
            }
            if (photoStatus != PhotoChangeResult.OK.name) {
                return CardSetupOutcome(
                    assignStatus = CardSetupOutcome.NOT_ATTEMPTED,
                    photoStatus = photoStatus,
                    isSuccess = false,
                )
            }
        }

        val assignStatus = setupAssignVirtualAccess(installationId)
        val success = assignStatus == AssignAccessResult.OK.name
        if (success) {
            clearDeviceBinding()
            // The card is on this phone now, whatever custody said before -
            // claiming it here is exactly what takes it back off a watch. Left
            // alone, a stale REVOKED survived setup and Settings went on
            // offering to bring back a card that was already home.
            reclaimToPhone()
            if (photoStatus == PhotoChangeResult.OK.name) {
                cachedSnapshot()?.let { markPhotoPending(it) }
            }
        }
        return CardSetupOutcome(assignStatus, photoStatus, success)
    }

    suspend fun setupAssignVirtualAccess(installationId: String): String {
        val outcome = guard {
            val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
            Outcome.Success(provider.assignVirtualAccess(session, installationId))
        }
        return when (outcome) {
            is Outcome.Success -> outcome.value.name
            is Outcome.Failure -> "${outcome.reason.name}: ${outcome.message}"
        }
    }

    // --------------------------------------------------------- notifications
    suspend fun loadNotifications(): Outcome<List<Notification>> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.loadNotifications(session))
    }

    suspend fun unseenNotificationCount(): Outcome<Int> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.unseenNotificationCount(session))
    }

    suspend fun markNotificationsRead(ids: List<Int>): Outcome<Unit> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        provider.markNotificationsRead(session, ids)
        Outcome.Success(Unit)
    }

    suspend fun loadNotificationConsents(): Outcome<NotificationConsents?> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        Outcome.Success(provider.loadNotificationConsents(session))
    }

    /** Non-generic bridge for Swift. */
    suspend fun fetchNotifications(): NotificationsResult =
        NotificationsResult.from(loadNotifications())

    suspend fun fetchUnseenCount(): Int =
        unseenNotificationCount().successOrNull ?: 0

    /**
     * Records a consent decision - always both, together.
     *
     * The wire accepts a null for either, and the official app's
     * `NotificationManager.UpdateNotificationConsent` shows the two shapes it
     * ever sends: `(null, null)` to register the device token and language,
     * or both booleans when a screen records a decision. A capture showed the
     * server answering the third shape, `(null, true)`, with a bare 500. So
     * that shape is not expressible from here: a decision is both booleans,
     * and registering is [registerNotificationDevice].
     */
    suspend fun setNotificationConsents(marketing: Boolean, system: Boolean): Outcome<Unit> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        provider.setNotificationConsents(session, marketing, system)
        Outcome.Success(Unit)
    }

    /**
     * Tells the backend about this device without touching any consent: the
     * `(null, null)` upsert the official app sends at login, on a push-token
     * refresh, and on a language change. Null leaves each consent exactly as
     * the account holds it, so this can be called freely.
     */
    suspend fun registerNotificationDevice(): Outcome<Unit> = guard {
        val session = validSession() ?: return@guard Outcome.Failure(FailureReason.AUTH_REQUIRED, "Not signed in")
        provider.setNotificationConsents(session, marketing = null, system = null)
        Outcome.Success(Unit)
    }

    // ------------------------------------------------------------------ code
    /**
     * Resolves the snapshot's credential against now, corrected to the server
     * clock when the offset is known. Pure; safe to call every second.
     */
    fun renderCode(snapshot: CardSnapshot): RenderedCode {
        val offset = serverTimeOffsetMillis
        return CheckInCodeEngine.render(
            credential = snapshot.credential,
            nowMillis = clock.nowMillis() + (offset ?: 0L),
            serverTime = offset != null,
        )
    }

    fun needsCodeRefresh(snapshot: CardSnapshot): Boolean =
        CheckInCodeEngine.needsRefresh(snapshot.credential, clock.nowMillis())

    /** The exact bytes handed to the watch. See docs/WATCH.md. */
    fun watchPayload(snapshot: CardSnapshot): String = SnapshotCodec.encode(snapshot)

    // ------------------------------------------------------ card custody
    private val transferJson = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    fun readTransferState(): CardTransferState =
        secureStore.read(StoreKeys.TRANSFER_STATE)?.let {
            runCatching { transferJson.decodeFromString(CardTransferState.serializer(), it) }.getOrNull()
        } ?: CardTransferState()

    fun writeTransferState(state: CardTransferState) {
        secureStore.write(
            StoreKeys.TRANSFER_STATE,
            transferJson.encodeToString(CardTransferState.serializer(), state),
        )
    }

    val cardLocation: CardLocation get() = readTransferState().location

    /**
     * @param watchDeviceId identifies the watch being handed the card, so a
     * second paired watch cannot pick it up. Kotlin default arguments are not
     * exported to Swift, so it is required rather than defaulted; pass null
     * only when the watch has not identified itself yet.
     */
    fun transferToWatch(watchDeviceId: String?) {
        // The standalone stamp is refreshed alongside the state's own field:
        // the 48-hour revoke window prefers the standalone one, and a stamp
        // left over from days ago would open the window the moment the card
        // was handed across - a revoke offered for a transfer seconds old.
        secureStore.write(StoreKeys.WATCH_CONTACT, clock.nowMillis().toString())
        writeTransferState(
            CardTransferState(
                location = CardLocation.WATCH,
                transferredAtMillis = clock.nowMillis(),
                lastWatchContactMillis = clock.nowMillis(),
                watchDeviceId = watchDeviceId,
                custodyChangedAtMillis = clock.nowMillis(),
            ),
        )
    }

    /** The stamp to send with a custody instruction. See [CardTransferState]. */
    val custodyChangedAtMillis: Long get() = readTransferState().custodyChangedAtMillis ?: 0L

    /**
     * True when [deviceId] is a watch other than the one holding the card.
     *
     * Lenient in both unknown directions on purpose: a card that is not on a
     * watch has no holder to defend, and a transfer made before the holder was
     * recorded - or a watch that does not name itself - is accepted rather than
     * revoked. Cutting a card off on a guess is worse than the duplicate this
     * prevents.
     */
    fun isForeignWatch(deviceId: String?): Boolean {
        val state = readTransferState()
        if (state.location != CardLocation.WATCH) return false
        val holder = state.watchDeviceId ?: return false
        if (deviceId == null) return false
        // GUIDs are case-insensitive; only their spelling varies by platform.
        return !deviceId.equals(holder, ignoreCase = true)
    }

    /** Records which watch is holding the card, once it has said so. */
    fun recordWatchDeviceId(deviceId: String) {
        val current = readTransferState()
        if (current.location == CardLocation.WATCH && current.watchDeviceId == null) {
            writeTransferState(current.copy(watchDeviceId = deviceId))
        }
    }

    // -------------------------------------------------------- device binding
    /**
     * The device a credential is bound to on the server, when it has one.
     * Credentials without a device binding - static or TOTP ones - return null,
     * and nothing below applies to them.
     */
    fun credentialDeviceId(credential: CheckInCredential): String? =
        (credential as? CheckInCredential.Multisport)?.installationId

    fun readDeviceBinding(): DeviceBinding =
        secureStore.read(StoreKeys.DEVICE_BINDING)?.let {
            runCatching { transferJson.decodeFromString(DeviceBinding.serializer(), it) }.getOrNull()
        } ?: DeviceBinding()

    fun writeDeviceBinding(binding: DeviceBinding) {
        secureStore.write(
            StoreKeys.DEVICE_BINDING,
            transferJson.encodeToString(DeviceBinding.serializer(), binding),
        )
    }

    /** True once the card has been activated on some other device. */
    val isDeviceSuperseded: Boolean get() = readDeviceBinding().isSuperseded

    /**
     * Checks the card's device registration against the one this install claims,
     * and records the answer.
     *
     * First sight adopts whatever the server reports. After that a different id
     * means the member activated the card somewhere else, and this phone *and*
     * its watch are both the old device - so the result sticks until the
     * registration comes back to us, which it does if the member re-activates
     * here. Nothing else clears it, deliberately: a supersede that a refresh
     * could shrug off would not be worth having.
     */
    fun reconcileDeviceBinding(snapshot: CardSnapshot): DeviceBindingChange {
        val current = credentialDeviceId(snapshot.credential)
        val localId = localInstallationId

        // Generate mode: the card is active here only while THIS device is the
        // registered one. Any other id (or none) means "set up on this device".
        if (localId != null) {
            if (current != null && current == localId) {
                // The baseline refresh rides the *transition* out of
                // superseded, never the steady state. Re-stamping on every
                // load minted PHONE stamps newer than a queued transfer's
                // instruction, and a routine sync during the hand-off window
                // then outranked the hand-off itself - the watch was demoted
                // or the transfer arrived pre-dated, and custody split.
                val regained = readDeviceBinding().isSuperseded
                adopt(current)
                if (regained) refreshCustodyBaselineIfHome()
                return DeviceBindingChange.ADOPTED
            }
            if (current == null) {
                // Registered nowhere is an invitation, not a superseding:
                // no other device holds the card, so nothing here has been
                // retired. Stamping SUPERSEDED sent the watch "card is on
                // another device" for a card that was never set up at all.
                return DeviceBindingChange.UNCHANGED
            }
            val binding = readDeviceBinding()
            if (!binding.isSuperseded || binding.installationId != localId) {
                writeDeviceBinding(
                    DeviceBinding(
                        installationId = localId,
                        boundAtMillis = clock.nowMillis(),
                        supersededAtMillis = clock.nowMillis(),
                        supersededByInstallationId = current,
                    ),
                )
            }
            return DeviceBindingChange.SUPERSEDED
        }

        // Copy mode: adopt whatever the server reports on first sight, then mark
        // superseded if that registered id ever changes.
        if (current == null) return DeviceBindingChange.UNCHANGED
        val binding = readDeviceBinding()
        val claimed = binding.installationId

        if (binding.isSuperseded) {
            if (claimed != null && claimed.equals(current, ignoreCase = true)) {
                adopt(current)
                // Copy mode regains the registration here; without the refresh
                // a revoke sent during the superseded spell outranked every
                // later sync for good, exactly the bug the generate path fixes.
                refreshCustodyBaselineIfHome()
                return DeviceBindingChange.ADOPTED
            }
            return DeviceBindingChange.SUPERSEDED
        }

        if (claimed == null) {
            adopt(current)
            return DeviceBindingChange.ADOPTED
        }
        // Case-insensitive throughout: this app writes GUIDs uppercase and the
        // server writes them lowercase, so exact equality would call every
        // device superseded by itself.
        if (claimed.equals(current, ignoreCase = true)) return DeviceBindingChange.UNCHANGED

        writeDeviceBinding(
            binding.copy(
                supersededAtMillis = clock.nowMillis(),
                supersededByInstallationId = current,
            ),
        )
        return DeviceBindingChange.SUPERSEDED
    }

    /** True when there is no code for this device and it needs setting up here. */
    fun cardNeedsSetup(snapshot: CardSnapshot): Boolean =
        snapshot.credential is CheckInCredential.None

    /** Forgets the binding, so the next snapshot adopts whatever is current. */
    fun clearDeviceBinding() {
        secureStore.delete(StoreKeys.DEVICE_BINDING)
    }

    private fun adopt(installationId: String) {
        writeDeviceBinding(
            DeviceBinding(installationId = installationId, boundAtMillis = clock.nowMillis()),
        )
    }

    /**
     * Freshens the PHONE custody stamp when this device holds virtual access.
     *
     * A revoke sent while custody sat on the phone was stamped with wall-clock
     * time but recorded nowhere here, so once the trigger cleared, every later
     * sync still carried the older stored stamp and the watch stayed REVOKED
     * with nothing on the phone able to outrank it. Regaining (or confirming)
     * the registration is the moment the phone can honestly restate custody.
     * Only when custody is already PHONE: a card genuinely on the watch is not
     * the phone's to restate.
     */
    private fun refreshCustodyBaselineIfHome() {
        val state = readTransferState()
        if (state.location == CardLocation.PHONE) {
            writeTransferState(state.copy(custodyChangedAtMillis = clock.nowMillis()))
        }
    }

    fun recordWatchContact() {
        // Every contact, whatever the custody - and never through the transfer
        // state. Writing the stamp into that record meant read-copy-write of
        // custody itself, and a contact racing a transfer could write the old
        // custody back over the new: the watch said "transferred", the phone
        // said "transfer?". The stamp owns its key; custody owns its record.
        secureStore.write(StoreKeys.WATCH_CONTACT, clock.nowMillis().toString())
    }

    /** When the watch last spoke to this phone, if it ever has. */
    val watchLastContactMillis: Long? get() = secureStore.read(StoreKeys.WATCH_CONTACT)?.toLongOrNull()

    fun reclaimToPhone() {
        writeTransferState(
            CardTransferState(
                location = CardLocation.PHONE,
                custodyChangedAtMillis = clock.nowMillis(),
            ),
        )
    }

    fun revokeFromWatch() {
        writeTransferState(
            CardTransferState(
                location = CardLocation.REVOKED,
                custodyChangedAtMillis = clock.nowMillis(),
            ),
        )
    }

    fun canRevokeAfterDisconnect(): Boolean {
        val state = readTransferState()
        if (state.location != CardLocation.WATCH) return false
        val lastContact = watchLastContactMillis ?: state.lastWatchContactMillis ?: return false
        val elapsed = clock.nowMillis() - lastContact
        return elapsed >= 48L * 3_600_000
    }

    fun storedCredentialsJson(): String? = secureStore.read(StoreKeys.CREDENTIALS)

    companion object {
        /**
         * How often the card screen asks about a refused check-in, in millis.
         * The official app's `FailedVisitCallLoop` re-arms at three seconds; a
         * reader tuned to that cadence has its reason on screen within the
         * same beat.
         */
        const val FAILED_VISIT_POLL_MILLIS: Long = 3_000L
    }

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
        if (!session.isExpired(clock.nowMillis())) {
            return session
        }
        // A provider that refreshes: exchange the (refresh) token.
        if (provider.capabilities.sessionRefresh) {
            val refreshed = runCatchingCancellable { provider.refreshSession(session) }.getOrNull()
                ?: return session
            writeSession(refreshed)
            return refreshed
        }
        // A provider that cannot refresh (MultiSport): sign in again from the
        // stored credentials, the way the official app does.
        val credentials = readCredentials() ?: return session
        val renewed = runCatchingCancellable {
            provider.signIn(SignInRequest(credentials.identifier, credentials.secret, credentials.deviceId))
        }.getOrNull() ?: return session
        writeSession(renewed)
        renewed
    }

    private fun readCredentials(): StoredCredentials? =
        secureStore.read(StoreKeys.CREDENTIALS)?.let {
            runCatching { json.decodeFromString(StoredCredentials.serializer(), it) }.getOrNull()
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
