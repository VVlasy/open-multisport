package app.openmultisport.android

import android.app.Application
import android.graphics.Bitmap
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CardSetupOutcome
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceFingerprint
import app.openmultisport.core.model.DeviceRegistrationInfo
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.NotificationConsents
import app.openmultisport.core.model.NotificationsResult
import app.openmultisport.core.model.Outcome
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.provider.demo.DemoBackend
import app.openmultisport.core.sync.WatchKind
import app.openmultisport.core.sync.WatchSync
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Phone-side state, the Android twin of `CardModel.swift`.
 *
 * It keeps two things apart on purpose: the snapshot, which changes when the
 * network says so, and the rendered code, which changes with the clock alone.
 * Everything a screen branches on beyond those two is published as [Facts],
 * recomputed whenever anything that feeds it changes - custody, the device
 * binding and the photo status are all computed reads on the client, and a
 * stored copy would sit there being wrong.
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

    data class Facts(
        val cardLocation: CardLocation = CardLocation.PHONE,
        /** True once the card has been activated on some other device, which retires this phone and its watch together. */
        val isDeviceSuperseded: Boolean = false,
        val supersededByDeviceId: String? = null,
        /** No usable code here: registered nowhere, or to a device that is not this one. */
        val needsCardSetup: Boolean = false,
        /** The server has the card registered to no device at all. */
        val isCardUnregistered: Boolean = false,
        /** Registered somewhere, just not here. */
        val isRegisteredElsewhere: Boolean = false,
        val isPhotoRejected: Boolean = false,
        /** Pending, re-verification or rejected: the watch refuses to draw a code in any of these. */
        val isPhotoUnvalidated: Boolean = false,
        val canRevokeFromWatch: Boolean = false,
        /**
         * Which install the card is registered to, as far as this device
         * knows without asking. Its id in clear when the phone may hold one,
         * its fingerprint while the card is out on the watch.
         */
        val registeredInstallationId: String? = null,
        /** Whether that registration is this install's, held here or on its watch. */
        val isRegisteredToThisInstall: Boolean = false,
        val bindingInstallationId: String? = null,
        val setupPhoneNumber: String? = null,
        /** Derived from the clock alone, so a "new code in Ns" label would be meaningless. */
        val isLiveCode: Boolean = false,
        /** The account the snapshot belongs to, for anything stored per member. */
        val accountId: String? = null,
        val loginDeviceMode: LoginDeviceMode = LoginDeviceMode.GENERATE,
        val providerId: String = "",
        /** This install's id while the phone holds it; empty in copy mode or while a watch has it. */
        val installationId: String = "",
        /** SHA-256 of this install's id, wherever the id is. Empty in copy mode. */
        val installationFingerprint: String = "",
        /** The id has gone to the watch with the card; the phone keeps the fingerprint only. */
        val isInstallationOnWatch: Boolean = false,
        /** Custody came back, the id has not yet: no code until the watch answers the reclaim. */
        val isAwaitingInstallationReturn: Boolean = false,
        /** Which kind of watch holds the card; null when it is not on a watch, or the kind was not recorded (Wear). */
        val holderWatchKind: WatchKind? = null,
        val isReviewMode: Boolean = false,
        val providerChoice: ProviderChoice = ProviderChoice.MULTISPORT,
    ) {
        val isCardOnWatch: Boolean get() = cardLocation == CardLocation.WATCH
    }

    companion object {
        /**
         * How often a clock-derived code is redrawn. Three seconds is what the
         * official app uses, so a reader tuned to its cadence sees the same.
         */
        const val LIVE_CODE_INTERVAL_MILLIS = 3_000L

        /** How often a foregrounded app re-asks the server on its own. */
        const val FOREGROUND_REFRESH_MILLIS = 5 * 60_000L
    }

    /** Where a hand-off goes: the Wear OS watch, or one Garmin by name. */
    sealed interface TransferTarget {
        data object Wear : TransferTarget
        data class Garmin(val device: GarminLink.GarminDevice) : TransferTarget
    }

    private val app: Application get() = getApplication()
    private var client: OpenMultisportClient = CoreEnvironment.client(application)
    val link: WearLink = WearLink.get(application)
    val garmin: GarminLink = GarminLink.get(application)

    /** The developer's reset: the Garmin forgotten, and the watch choice with it. */
    fun resetGarminConnection() {
        garmin.resetConnection()
        WatchChoice.set(getApplication(), null)
    }

    private val _snapshot = MutableStateFlow<CardSnapshot?>(null)
    val snapshot: StateFlow<CardSnapshot?> = _snapshot.asStateFlow()

    private val _code = MutableStateFlow<RenderedCode?>(null)
    val code: StateFlow<RenderedCode?> = _code.asStateFlow()

    private val _status = MutableStateFlow<Status>(Status.Idle)
    val status: StateFlow<Status> = _status.asStateFlow()

    /**
     * A check-in a reader has just turned away, in the operator's words. Set
     * by the poll below and cleared when the person dismisses the dialog.
     */
    private val _failedVisit = MutableStateFlow<FailedVisit?>(null)
    val failedVisit: StateFlow<FailedVisit?> = _failedVisit.asStateFlow()
    private var failedVisitPoll: Job? = null

    private val _isSignedIn = MutableStateFlow(false)
    val isSignedIn: StateFlow<Boolean> = _isSignedIn.asStateFlow()

    private val _lastUpdatedMillis = MutableStateFlow<Long?>(null)
    val lastUpdatedMillis: StateFlow<Long?> = _lastUpdatedMillis.asStateFlow()

    /** When the code on screen will next be re-derived. Display-only. */
    private val _nextCodeRefreshAtMillis = MutableStateFlow<Long?>(null)
    val nextCodeRefreshAtMillis: StateFlow<Long?> = _nextCodeRefreshAtMillis.asStateFlow()

    private val _facts = MutableStateFlow(Facts())
    val facts: StateFlow<Facts> = _facts.asStateFlow()

    private val _unseenCount = MutableStateFlow(0)
    val unseenCount: StateFlow<Int> = _unseenCount.asStateFlow()

    /** Bumped when the stored face changes, so the card redraws it. */
    private val _avatarRevision = MutableStateFlow(0)
    val avatarRevision: StateFlow<Int> = _avatarRevision.asStateFlow()

    /**
     * Once-per-run UI flags. On the model rather than in screen state,
     * because the language switch recreates the Activity - and flags that die
     * with it meant every switch re-announced the "card is elsewhere" sheet.
     */
    var hasAnnouncedElsewhere = false
    var hasOfferedSetup = false

    /** Bumped whenever the session or client changes, so a load that started under the old one cannot apply its result to the new. */
    private var loadGeneration = 0
    private var ticker: Job? = null
    private var foregroundRefresher: Job? = null
    private var isForeground = false

    init {
        _isSignedIn.value = client.isSignedIn
        val cached = client.cachedSnapshot()
        if (cached != null) {
            apply(cached)
        } else {
            _status.value = if (client.isSignedIn) Status.Idle else Status.NeedsSignIn
        }
        publishFacts()
        viewModelScope.launch { link.snapshotEvents.collect { apply(it, syncWatch = false) } }
        viewModelScope.launch {
            garmin.custodyRevision.collect {
                client.cachedSnapshot()?.let { apply(it, syncWatch = false) }
                publishFacts()
            }
        }
        viewModelScope.launch {
            link.custodyRevision.collect {
                // A custody change from a background path can also be the id
                // coming home, which rewrites the cached card: re-read it so
                // the code appears without waiting for a refresh.
                client.cachedSnapshot()?.let { apply(it, syncWatch = false) }
                publishFacts()
            }
        }
    }

    // ── Lifecycle ─────────────────────────────────────────────────────

    /**
     * Called when the app comes back to the front. A paused app's ticker is
     * stopped, so the code on screen is whatever it was when the app left;
     * redraw first, then start ticking again.
     */
    fun resume() {
        isForeground = true
        tick()
        startTicking()
        startForegroundRefresh()
    }

    fun suspend() {
        isForeground = false
        ticker?.cancel()
        ticker = null
        foregroundRefresher?.cancel()
        foregroundRefresher = null
    }

    val codeRefreshIntervalMillis: Long
        get() = if (_facts.value.isLiveCode) LIVE_CODE_INTERVAL_MILLIS else 1_000L

    /** Recomputes the displayed code from the clock. No network, no I/O. */
    private fun tick() {
        val snapshot = _snapshot.value ?: return
        _code.value = client.renderCode(snapshot)
        _nextCodeRefreshAtMillis.value = System.currentTimeMillis() + codeRefreshIntervalMillis
    }

    /** Ticks only while a code actually moves, and only while on screen. */
    private fun startTicking() {
        ticker?.cancel()
        ticker = null
        if (!isForeground) return
        val code = _code.value ?: return
        if (code.secondsRemaining == null) return
        ticker = viewModelScope.launch {
            while (isActive) {
                delay(codeRefreshIntervalMillis)
                tick()
            }
        }
    }

    /**
     * The facts behind the code - photo status, whether this device is still
     * the registered one - only change server-side. A signed-in app in the
     * foreground re-checks on a timer, so a revocation or a photo verdict
     * surfaces within minutes on its own.
     */
    private fun startForegroundRefresh() {
        foregroundRefresher?.cancel()
        foregroundRefresher = viewModelScope.launch {
            while (isActive) {
                delay(FOREGROUND_REFRESH_MILLIS)
                if (client.isSignedIn) loadNow(forceRefresh = true)
            }
        }
    }

    // ── Loading ───────────────────────────────────────────────────────

    fun load(forceRefresh: Boolean = false) {
        viewModelScope.launch { loadNow(forceRefresh) }
    }

    suspend fun loadNow(forceRefresh: Boolean) {
        if (!client.isSignedIn) {
            _status.value = Status.NeedsSignIn
            _isSignedIn.value = false
            return
        }
        if (_snapshot.value == null) _status.value = Status.Loading
        val generation = loadGeneration
        val result = if (forceRefresh) client.reloadSnapshot() else client.loadSnapshot(5 * 60_000)
        if (generation != loadGeneration) return
        val fresh = result.snapshot
        when {
            fresh != null -> apply(fresh)
            result.requiresSignIn -> _status.value = Status.NeedsSignIn
            result.isOffline && _snapshot.value != null ->
                _status.value = Status.Offline(result.failureMessage ?: "")
            else -> _status.value = Status.Failed(result.failureMessage ?: "")
        }
    }

    /** @return an error sentence, or null on success. */
    suspend fun signIn(identifier: String, secret: String): String? {
        _status.value = Status.Loading

        // The App Review door. These exact credentials switch the app onto its
        // own Demo backend before authenticating, dressed to look like
        // production while the reviewer is in it.
        if (CoreEnvironment.isReviewLogin(identifier, secret)) {
            CoreEnvironment.setProviderChoice(app, ProviderChoice.DEMO)
            CoreEnvironment.setReviewMode(app, true)
            replaceClient(CoreEnvironment.rebuildClient(app))
            DemoBackend.reset()
        } else if (CoreEnvironment.isReviewMode(app)) {
            // A normal sign-in after a review session takes the app back to the
            // real backend.
            CoreEnvironment.setReviewMode(app, false)
            CoreEnvironment.setProviderChoice(app, ProviderChoice.MULTISPORT)
            replaceClient(CoreEnvironment.rebuildClient(app))
        }

        // No device id passed: the core mints and keeps this install's own.
        val result = client.authenticate(identifier, secret)
        if (!result.isSuccess) {
            _status.value = Status.NeedsSignIn
            return result.failureMessage ?: "Sign in failed"
        }
        _isSignedIn.value = true
        publishFacts()
        loadNow(forceRefresh = true)
        refreshUnseenCount()
        return null
    }

    fun signOut() {
        viewModelScope.launch { signOutNow() }
    }

    /**
     * Every route out of an account passes through here, so this is the one
     * place the watch has to be told - and it is told before the session goes,
     * so there is still a link to say it over. It is told the account is gone
     * rather than that the card was revoked, so it clears itself instead of
     * sitting there explaining a card that no longer has an owner.
     */
    suspend fun signOutNow() {
        link.sendSignOut()
        garmin.sendSignOut()
        if (CoreEnvironment.isReviewMode(app)) {
            CoreEnvironment.setReviewMode(app, false)
            CoreEnvironment.setProviderChoice(app, ProviderChoice.MULTISPORT)
        }
        // A load still in flight belongs to the session being torn down.
        loadGeneration += 1
        hasAnnouncedElsewhere = false
        hasOfferedSetup = false
        val providerId = client.providerId
        // Match the official app: a signed-out install keeps no device identity
        // - the core forgets the id with the session - and no face.
        client.signOut()
        AvatarStore.delete(app, providerId)
        replaceClient(CoreEnvironment.rebuildClient(app))
        stopFailedVisitPolling()
        _failedVisit.value = null
        _status.value = Status.NeedsSignIn
        _isSignedIn.value = false
        _unseenCount.value = 0
    }

    /** Replaces the underlying client (after switching provider in Settings, say). */
    fun replaceClient(newClient: OpenMultisportClient) {
        ticker?.cancel()
        ticker = null
        loadGeneration += 1
        hasAnnouncedElsewhere = false
        hasOfferedSetup = false
        client = newClient
        _snapshot.value = null
        _code.value = null
        _lastUpdatedMillis.value = null
        _isSignedIn.value = client.isSignedIn
        val cached = client.cachedSnapshot()
        if (cached != null) {
            apply(cached)
        } else {
            _status.value = if (client.isSignedIn) Status.Idle else Status.NeedsSignIn
        }
        publishFacts()
    }

    // ── Custody ───────────────────────────────────────────────────────

    /**
     * Custody is not flipped here. The link moves it only when the watch
     * confirms delivery - until then the card stays usable on this phone, so
     * a hand-off that never lands cannot strand it.
     */
    fun transferToWatch() = transferToWatch(TransferTarget.Wear)

    /**
     * To the Wear OS watch over the Data Layer, or to one Garmin over Garmin
     * Connect Mobile. Same rule either way: custody moves when the watch
     * confirms, and the id goes with it.
     */
    fun transferToWatch(target: TransferTarget) {
        val snapshot = _snapshot.value ?: return
        if (_facts.value.needsCardSetup) return
        when (target) {
            TransferTarget.Wear -> link.sendTransfer(snapshot, client.storedCredentialsJson() ?: "", CoreEnvironment.storedSessionJson(getApplication()))
            is TransferTarget.Garmin -> garmin.sendTransfer(snapshot, target.device)
        }
        // The watch taken is the member's watch from now on.
        WatchChoice.set(getApplication(), if (target is TransferTarget.Garmin) WatchChoice.Kind.GARMIN else WatchChoice.Kind.WEAR)
        publishFacts()
    }

    /** The sheet was closed with the hand-off still unconfirmed: it is withdrawn. */
    fun cancelTransfer(target: TransferTarget?) {
        when (target) {
            is TransferTarget.Garmin -> garmin.cancelTransfer()
            else -> link.cancelTransfer()
        }
        publishFacts()
    }

    /** The member's choice of watch; the card screen, the transfer and Settings follow it. */
    val watchChoice: StateFlow<WatchChoice.Kind?> = WatchChoice.current

    /** Choosing Garmin is what starts the Garmin link and asks Garmin Connect for its watches. */
    fun chooseWatch(kind: WatchChoice.Kind) {
        WatchChoice.set(getApplication(), kind)
        if (kind == WatchChoice.Kind.GARMIN) {
            garmin.activate()
            garmin.refreshDevices()
        }
    }

    /**
     * The hand-offs on offer: the Wear OS watch when it has the app, and every
     * Garmin that does. More than one and the sheet asks; the one taken becomes
     * the member's choice of watch.
     */
    fun transferTargets(): List<TransferTarget> = buildList {
        if (link.isWatchAppInstalled.value) add(TransferTarget.Wear)
        garmin.devices.value.filter { it.appInstalled }.forEach { add(TransferTarget.Garmin(it)) }
    }

    private val isHolderGarmin: Boolean get() = client.holderWatchKind == WatchKind.GARMIN

    /**
     * Local custody flips at once - the phone is the authority over custody.
     * The id is another matter: it left with the card, and comes back only
     * in the watch's answer, so until then `isAwaitingInstallationReturn` is
     * true and the screen draws no code. The sheet waits for that answer,
     * which is also the moment the watch has let go.
     */
    /**
     * The return called off before the watch answered: whichever link was
     * waiting stops, and custody goes back to the watch, which still holds
     * the id. Should the watch answer after all, the id's arrival flips
     * custody here again - custody follows the id.
     */
    fun cancelReclaim() {
        if (garmin.isReclaimPending.value) {
            val holder = garmin.holderDeviceIdentifier
            garmin.cancelReclaim()
            client.transferToWatchOfKind(holder?.toString(), WatchKind.GARMIN)
        } else {
            val holder: String? = link.lastWatchDeviceId.value
            link.cancelReclaim()
            client.transferToWatchOfKind(holder, null)
        }
        publishFacts()
    }

    fun reclaimToPhone() {
        val fromGarmin = isHolderGarmin
        client.reclaimToPhone()
        if (fromGarmin) garmin.sendReclaim(client.custodyChangedAtMillis) else link.sendReclaim(client.custodyChangedAtMillis)
        publishFacts()
        _snapshot.value?.let { link.reconcile(it) }
    }

    /**
     * The 48-hour rule: a watch that has not spoken for two days can have its
     * card withdrawn. The id went with the watch and is lost with it; the
     * card is set up here again with a fresh one.
     */
    fun revokeFromWatch() {
        val fromGarmin = isHolderGarmin
        client.revokeFromWatch()
        if (fromGarmin) garmin.sendRevoke(WatchSync.REASON_WITHDRAWN, stamp = client.custodyChangedAtMillis)
        else link.sendRevoke(WatchSync.REASON_WITHDRAWN, stamp = client.custodyChangedAtMillis)
        publishFacts()
    }

    /**
     * From REVOKED (or an unclear state) back to the phone. Deliberately not
     * the same as [reclaimToPhone]: the watch has already been sent the
     * revoke, so there is nothing to wait for and a second instruction would
     * contradict it. The next sync makes the watch a mirror again.
     */
    /** Whether the watch holding the card can be reached right now. */
    fun isHolderReachable(): Boolean = if (isHolderGarmin) garmin.isHolderConnected else link.isWatchReachable.value

    /** The revoke, for a watch that is not here to answer, and the Garmin forgotten as the watch along with it. */
    fun forceRemoveFromWatch() {
        // The holder's kind from the links too: during a return custody has
        // already flipped here, and the client no longer names the watch.
        val fromGarmin = isHolderGarmin || garmin.isReclaimPending.value
        if (fromGarmin) garmin.cancelReclaim() else link.cancelReclaim()
        client.revokeFromWatch()
        if (fromGarmin) garmin.sendRevoke(WatchSync.REASON_WITHDRAWN, stamp = client.custodyChangedAtMillis)
        else link.sendRevoke(WatchSync.REASON_WITHDRAWN, stamp = client.custodyChangedAtMillis)
        if (fromGarmin) garmin.forgetHolder()
        publishFacts()
    }

    /**
     * The id taken back from the server for a watch the app is gone from:
     * the client's call decides, and on success the link that was waiting is
     * let go and the watch told, in case the app ever comes back there.
     */
    suspend fun restoreFromServer(): Boolean {
        val fromGarmin = isHolderGarmin || garmin.isReclaimPending.value
        if (!client.restoreCardFromServer().isSuccess) return false
        if (fromGarmin) garmin.cancelReclaim() else link.cancelReclaim()
        if (fromGarmin) garmin.sendRevoke(WatchSync.REASON_WITHDRAWN, stamp = client.custodyChangedAtMillis)
        else link.sendRevoke(WatchSync.REASON_WITHDRAWN, stamp = client.custodyChangedAtMillis)
        if (fromGarmin) garmin.forgetHolder()
        publishFacts()
        _snapshot.value?.let { link.reconcile(it) }
        return true
    }

    fun useCardHereAgain() {
        client.reclaimToPhone()
        publishFacts()
        _snapshot.value?.let { link.reconcile(it) }
    }

    // ── Photo ─────────────────────────────────────────────────────────

    suspend fun photoChangeLimit(): String = client.fetchPhotoChangeLimit()

    /**
     * The request carries only the installation id; the image never leaves
     * the device. On success the face is kept locally and the card is flagged
     * as awaiting verification straight away, the way the official app does.
     */
    suspend fun submitPhotoChange(photo: Bitmap): String {
        val result = client.fetchSubmitPhotoChange()
        if (result == "OK") {
            AvatarStore.save(app, photo, client.providerId, _facts.value.accountId)
            _avatarRevision.value += 1
            _snapshot.value?.let { apply(client.markPhotoPending(it)) }
            loadNow(forceRefresh = true)
        }
        return result
    }

    /**
     * The whole of a photo change in copy mode: the stored avatar changes,
     * the watch's copy is refreshed, and nothing reaches the server - copy
     * mode exists to impersonate the registered device without disturbing it.
     */
    fun applyLocalAvatar(photo: Bitmap) {
        AvatarStore.save(app, photo, client.providerId, _facts.value.accountId)
        _avatarRevision.value += 1
        _snapshot.value?.let { link.reconcile(it) }
    }

    fun clearAvatar() {
        AvatarStore.delete(app, client.providerId)
        _avatarRevision.value += 1
        _snapshot.value?.let { link.reconcile(it) }
    }

    /**
     * Re-reads the photo status when a visit could just have resolved it.
     * Called as the card screen goes away, the moment after a reader has
     * scanned the code. Silent and cheap: nothing happens unless the answer
     * actually changed.
     */
    fun refreshPhotoStatusIfUnresolved() {
        viewModelScope.launch {
            client.refreshPhotoStatusIfUnresolved()?.let { apply(it) }
        }
    }

    // ── Card setup ────────────────────────────────────────────────────

    suspend fun requestSmsCode(phoneNumber: String, privacy: Boolean, marketing: Boolean): String =
        client.setupRequestSms(phoneNumber, privacy, marketing)

    /**
     * The id this device registers the card onto: the one it holds, minted
     * now if it has none - after a revoke, say, when the old one left with
     * the watch. Empty only while a watch still holds the id, and setup is
     * not offered in that state.
     */
    private fun setupInstallationId(): String = client.ensureInstallationId() ?: ""

    suspend fun confirmSmsCode(phoneNumber: String, code: Int): String {
        val result = client.setupConfirmSms(phoneNumber, code, setupInstallationId())
        publishFacts()
        // The account will answer for this device now.
        if (result == "OK") loadNow(forceRefresh = true)
        return result
    }

    /** The photo record then the card move, in the order the core defines. */
    suspend fun finishSetup(photo: Bitmap?, submitPhoto: Boolean): CardSetupOutcome {
        val outcome = client.finishCardSetup(setupInstallationId(), submitPhoto && photo != null)
        if (outcome.isSuccess) {
            if (photo != null && outcome.photoStatus == "OK") {
                AvatarStore.save(app, photo, client.providerId, _facts.value.accountId)
                _avatarRevision.value += 1
            }
            // The card now lives here, so the messages about it should arrive here.
            registerForNotifications()
            loadNow(forceRefresh = true)
        }
        return outcome
    }

    // ── Notifications ─────────────────────────────────────────────────

    suspend fun fetchNotifications(): NotificationsResult = client.fetchNotifications()

    /** Debounced a beat so a row that merely scrolled past is not marked on its way through. */
    fun markNotificationRead(id: Int) {
        viewModelScope.launch {
            delay(300)
            client.markNotificationsRead(listOf(id))
        }
    }

    suspend fun loadConsents(): NotificationConsents? = client.loadNotificationConsents().successOrNull

    /** @return the failure sentence, or null when saved. Both consents, always - the client takes no half-set pair. */
    suspend fun setConsents(marketing: Boolean, system: Boolean): String? =
        when (val result = client.setNotificationConsents(marketing, system)) {
            is Outcome.Success -> null
            is Outcome.Failure -> result.message
        }

    /** Registers this device with the backend's notifications, touching no consent. Fire-and-forget. */
    fun registerForNotifications() {
        viewModelScope.launch { client.registerNotificationDevice() }
    }

    fun refreshUnseenCount() {
        viewModelScope.launch {
            if (client.isSignedIn) _unseenCount.value = client.fetchUnseenCount()
        }
    }

    fun setUnseenCount(count: Int) {
        _unseenCount.value = count.coerceAtLeast(0)
    }

    // ── Diagnostics ───────────────────────────────────────────────────

    suspend fun checkMatchingDevice(): DeviceRegistrationInfo? = client.checkMatchingDevice().successOrNull

    suspend fun isSmsViaEmailAllowed(): Boolean? = client.isSmsViaEmailAllowed().successOrNull

    // ── Settings ──────────────────────────────────────────────────────

    /**
     * Switches which device id a login claims, and forgets the old binding.
     * Carried across a switch it can never match again, and the card would
     * stay blocked for good.
     */
    fun setLoginDeviceMode(mode: LoginDeviceMode) {
        client.clearDeviceBinding()
        CoreEnvironment.setLoginDeviceMode(app, mode)
        replaceClient(CoreEnvironment.rebuildClient(app))
        load(forceRefresh = true)
    }

    fun setProvider(choice: ProviderChoice) {
        CoreEnvironment.setProviderChoice(app, choice)
        replaceClient(CoreEnvironment.rebuildClient(app))
        load()
    }

    /**
     * The session belongs to the old region's account - and so does the
     * watch's copy of the card - so this goes through the full sign-out.
     */
    fun changeRegion(code: String) {
        viewModelScope.launch {
            signOutNow()
            CoreEnvironment.setRegion(app, code)
            replaceClient(CoreEnvironment.rebuildClient(app))
        }
    }

    /** First launch: picking a region selects the MultiSport backend for that country. */
    fun selectRegion(code: String) {
        CoreEnvironment.setRegion(app, code)
        CoreEnvironment.setProviderChoice(app, ProviderChoice.MULTISPORT)
        replaceClient(CoreEnvironment.rebuildClient(app))
        load()
    }

    /** Every demo control does the same two things: change the fake server, then make the app notice. */
    fun runDemo(change: () -> Unit) {
        change()
        load(forceRefresh = true)
    }

    // ── Refused visits ────────────────────────────────────────────────

    /**
     * Asks every few seconds whether a reader has refused the card, for as
     * long as the card screen is in front and the app is resumed. Same
     * cadence and stop rule as the official app's `FailedVisitCallLoop`, which
     * runs only while its code page is open and quits at the first answer.
     * The answer becomes a dialog the person dismisses; the code stays put,
     * because a code that vanished could not be tried again at the desk.
     */
    fun startFailedVisitPolling() {
        if (failedVisitPoll?.isActive == true) return
        failedVisitPoll = viewModelScope.launch {
            while (isActive) {
                delay(OpenMultisportClient.FAILED_VISIT_POLL_MILLIS)
                // Only while there is a code here a reader could have refused.
                val facts = _facts.value
                if (!client.isSignedIn || facts.needsCardSetup || facts.isCardOnWatch || _code.value == null) continue
                val refused = client.fetchFailedVisit() ?: continue
                _failedVisit.value = refused
                break
            }
        }
    }

    fun stopFailedVisitPolling() {
        failedVisitPoll?.cancel()
        failedVisitPoll = null
    }

    fun dismissFailedVisit() {
        _failedVisit.value = null
    }

    // ── Photo status override ─────────────────────────────────────────

    /** The developer override by enum name; null means the server's answer stands. */
    val photoStatusOverrideName: String? get() = client.photoStatusOverrideName

    /**
     * Forces the photo status through the core, so the notice here and the
     * watch's warning change together: the re-read snapshot goes through
     * [apply], which is also what reconciles the wrist.
     */
    fun setPhotoStatusOverride(name: String?) {
        client.setPhotoStatusOverrideNamed(name)?.let { apply(it) }
    }

    // ── Internals ─────────────────────────────────────────────────────

    private fun apply(snapshot: CardSnapshot, syncWatch: Boolean = true) {
        // Settle the device binding before the screen reads it, so a card that
        // now lives on another device blocks the code instead of showing a
        // stale one. Every path in needs this - the cached snapshot applied at
        // init and after a provider switch, not only a fresh load.
        client.reconcileDeviceBinding(snapshot)
        _snapshot.value = snapshot
        _lastUpdatedMillis.value = snapshot.generatedAtMillis
        publishFacts()
        _code.value = client.renderCode(snapshot)
        _nextCodeRefreshAtMillis.value = System.currentTimeMillis() + codeRefreshIntervalMillis
        _status.value = Status.Ready
        _isSignedIn.value = client.isSignedIn
        startTicking()
        // Handles both halves: sync while the card is on the phone, and cut
        // the watch off if the server changed the device id the card is bound to.
        if (syncWatch) {
            link.reconcile(snapshot)
            garmin.reconcile(snapshot)
        }
        publishFacts()
    }

    private fun publishFacts() {
        val snapshot = _snapshot.value
        val superseded = client.isDeviceSuperseded
        val unregistered = snapshot?.let { client.cardNeedsSetup(it) } ?: false
        val needsSetup = snapshot != null && (unregistered || superseded)
        val elsewhere = if (snapshot == null) superseded else superseded && !unregistered
        val photo = snapshot?.photoVerificationStatus
        val credential = snapshot?.credential
        _facts.value = Facts(
            cardLocation = client.cardLocation,
            isDeviceSuperseded = superseded,
            supersededByDeviceId = client.readDeviceBinding().supersededByInstallationId,
            needsCardSetup = needsSetup,
            isCardUnregistered = unregistered,
            isRegisteredElsewhere = elsewhere,
            isPhotoRejected = photo == PhotoVerificationStatus.REJECTED,
            isPhotoUnvalidated = photo == PhotoVerificationStatus.REJECTED ||
                photo == PhotoVerificationStatus.UNVERIFIED ||
                photo == PhotoVerificationStatus.REVERIFICATION,
            canRevokeFromWatch = client.canRevokeAfterDisconnect(),
            registeredInstallationId = credential?.let { client.credentialDeviceId(it) ?: client.credentialFingerprint(it) }
                ?: client.readDeviceBinding().installationId
                ?: client.readDeviceBinding().effectiveFingerprint,
            // By fingerprint: the comparison has to work with the id on the
            // watch, when neither side of it is in clear on this phone.
            isRegisteredToThisInstall = DeviceFingerprint.equal(
                credential?.let { client.credentialFingerprint(it) } ?: client.readDeviceBinding().effectiveFingerprint,
                client.installationFingerprint,
            ),
            bindingInstallationId = client.readDeviceBinding().installationId,
            setupPhoneNumber = client.setupPhoneNumber,
            isLiveCode = when (credential) {
                is CheckInCredential.Multisport -> true
                is CheckInCredential.Rotating -> credential.periodSeconds <= 2
                else -> false
            },
            accountId = snapshot?.member?.id ?: snapshot?.card?.id,
            loginDeviceMode = CoreEnvironment.loginDeviceMode(app),
            providerId = client.providerId,
            installationId = client.installationId ?: "",
            installationFingerprint = client.installationFingerprint ?: "",
            isInstallationOnWatch = client.isInstallationOnWatch,
            isAwaitingInstallationReturn = client.isAwaitingInstallationReturn,
            holderWatchKind = client.holderWatchKind,
            isReviewMode = CoreEnvironment.isReviewMode(app),
            providerChoice = CoreEnvironment.providerChoice(app),
        )
    }
}
