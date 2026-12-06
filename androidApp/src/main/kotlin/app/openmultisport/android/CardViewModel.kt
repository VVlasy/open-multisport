package app.openmultisport.android

import android.app.Application
import android.graphics.Bitmap
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.cards.LocalCard
import app.openmultisport.core.model.CardSetupOutcome
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceRegistrationInfo
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.NotificationConsents
import app.openmultisport.core.model.NotificationsResult
import app.openmultisport.core.model.Outcome
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.provider.demo.DemoBackend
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
 * recomputed whenever anything that feeds it changes - the device binding
 * and the photo status are all computed reads on the client, and a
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
        /** Which install the card is registered to, as far as this device knows without asking. */
        val registeredInstallationId: String? = null,
        val bindingInstallationId: String? = null,
        val setupPhoneNumber: String? = null,
        /** Derived from the clock alone, so a "new code in Ns" label would be meaningless. */
        val isLiveCode: Boolean = false,
        /** The account the snapshot belongs to, for anything stored per member. */
        val accountId: String? = null,
        val loginDeviceMode: LoginDeviceMode = LoginDeviceMode.GENERATE,
        val providerId: String = "",
        val installationId: String = "",
        val isReviewMode: Boolean = false,
        val providerChoice: ProviderChoice = ProviderChoice.MULTISPORT,
        /** Each account type's backend, live or demo. */
        val backends: Map<ProviderChoice, CardBackend> = emptyMap(),
    ) {
        /** The account card in use is on the demo backend. */
        val isDemo: Boolean get() = backends[providerChoice] == CardBackend.DEMO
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

    private val app: Application get() = getApplication()
    private var client: OpenMultisportClient = CoreEnvironment.client(application)
    val link: WearLink = WearLink.get(application)

    /** Garmin watches: mirrors like the Wear OS watch, reached through Garmin Connect. */
    val garmin: GarminLink = GarminLink.get(application)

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

    /**
     * The account cards signed in besides the one in use, each with the card
     * it last showed (or null before it has shown one). Several accounts live
     * side by side, each in its own namespace; one at a time is live here -
     * its client, its watch mirror, its alerts - and opening another card
     * makes that one live.
     */
    private val _otherAccounts = MutableStateFlow<Map<ProviderChoice, CardSnapshot?>>(emptyMap())
    val otherAccounts: StateFlow<Map<ProviderChoice, CardSnapshot?>> = _otherAccounts.asStateFlow()

    /** Re-reads which other accounts are signed in, and their cards. */
    fun refreshOtherAccounts() {
        val active = CoreEnvironment.providerChoice(app)
        _otherAccounts.value = if (!CoreEnvironment.keepsAccountsApart(app)) emptyMap() else
            ProviderChoice.entries
                .filter { it != active && CoreEnvironment.isSignedIn(app, it) }
                .associateWith { CoreEnvironment.storedSnapshot(app, it) }
    }

    /**
     * Makes another account card the live one. The one that was live stays
     * signed in, in its own namespace, and is a tile in the wallet like any other.
     */
    fun activate(provider: ProviderChoice) {
        if (provider == CoreEnvironment.providerChoice(app)) return
        // A signed-in account still in the old shared layout would be moved
        // under the other type by its client: keep it where it is.
        if (!CoreEnvironment.keepsAccountsApart(app) && client.isSignedIn) return
        setProvider(provider)
    }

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

    /** True when the stored face is a photo the service's staff have yet to approve. */
    private val _memberPhotoAwaitingApproval = MutableStateFlow(false)
    val memberPhotoAwaitingApproval: StateFlow<Boolean> = _memberPhotoAwaitingApproval.asStateFlow()

    /**
     * The person's own cards - scanned or typed in, no account behind them.
     * Read from the store on every change rather than cached, because the
     * store is the truth and the list is tiny.
     */
    private val _localCards = MutableStateFlow(CoreEnvironment.localCards(application).list())
    val localCards: StateFlow<List<LocalCard>> = _localCards.asStateFlow()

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
        refreshOtherAccounts()
        viewModelScope.launch { link.snapshotEvents.collect { apply(it, syncWatch = false) } }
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
            fresh != null -> {
                apply(fresh)
                adoptMemberPhoto()
            }
            result.requiresSignIn -> _status.value = Status.NeedsSignIn
            result.isOffline && _snapshot.value != null ->
                _status.value = Status.Offline(result.failureMessage ?: "")
            else -> _status.value = Status.Failed(result.failureMessage ?: "")
        }
    }

    /** Which inline photo was last stored, so the same one is not decoded and written again on every refresh. */
    private var memberPhotoSignature: Int? = null

    /**
     * A service that sends the member's photo with the profile, rather than a
     * link to it, has it kept as the card's stored face - the same file a
     * photo set by hand goes in. Does nothing for every other service.
     */
    private suspend fun adoptMemberPhoto() {
        val source = client
        val base64 = source.memberPhotoBase64() ?: return
        val waiting = source.isMemberPhotoAwaitingApproval()
        if (source !== client) return
        _memberPhotoAwaitingApproval.value = waiting
        val signature = base64.hashCode()
        if (signature == memberPhotoSignature || source !== client) return
        val photo = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            runCatching {
                val bytes = android.util.Base64.decode(base64, android.util.Base64.DEFAULT)
                android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            }.getOrNull()
        } ?: return
        memberPhotoSignature = signature
        AvatarStore.save(app, photo, client.providerId, _facts.value.accountId)
        _avatarRevision.value += 1
    }

    /** @return an error sentence, or null on success. */
    suspend fun signIn(identifier: String, secret: String): String? {
        _status.value = Status.Loading

        // The App Review door. These exact credentials switch the app onto its
        // own Demo backend before authenticating, dressed to look like
        // production while the reviewer is in it.
        if (CoreEnvironment.isReviewLogin(identifier, secret)) {
            CoreEnvironment.setProviderChoice(app, ProviderChoice.MULTISPORT)
            CoreEnvironment.setBackend(app, ProviderChoice.MULTISPORT, CardBackend.DEMO)
            CoreEnvironment.setReviewMode(app, true)
            replaceClient(CoreEnvironment.rebuildClient(app))
            DemoBackend.reset()
        } else if (CoreEnvironment.isReviewMode(app)) {
            // A normal sign-in after a review session takes the app back to the
            // real backend.
            CoreEnvironment.setReviewMode(app, false)
            CoreEnvironment.setBackend(app, ProviderChoice.MULTISPORT, CardBackend.LIVE)
            replaceClient(CoreEnvironment.rebuildClient(app))
        }

        val result = client.authenticate(identifier, secret, CoreEnvironment.deviceId(app))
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
        if (CoreEnvironment.isReviewMode(app)) {
            CoreEnvironment.setReviewMode(app, false)
            CoreEnvironment.setBackend(app, ProviderChoice.MULTISPORT, CardBackend.LIVE)
        }
        // A load still in flight belongs to the session being torn down.
        loadGeneration += 1
        hasAnnouncedElsewhere = false
        hasOfferedSetup = false
        val providerId = client.providerId
        val signingOut = CoreEnvironment.providerChoice(app)
        client.signOut()
        // Match the official app: a signed-out install keeps no device identity
        // and no face. The device id is MultiSport's - the installation it
        // registers the card to - so it goes only with a MultiSport account;
        // another service signing out must not knock MultiSport's card off.
        if (signingOut == ProviderChoice.MULTISPORT) CoreEnvironment.clearDeviceId(app)
        AvatarStore.delete(app, providerId)
        // And rebuild around the new id: the client is told which installation
        // is *this* one when it is constructed, so a client left over from
        // before the sign-out still answers with the id just thrown away.
        replaceClient(CoreEnvironment.rebuildClient(app))
        stopFailedVisitPolling()
        _failedVisit.value = null
        _status.value = Status.NeedsSignIn
        _isSignedIn.value = false
        _unseenCount.value = 0
        // Another account still signed in takes over as the live one.
        _otherAccounts.value.keys.firstOrNull()?.let { activate(it) }
    }

    /** Replaces the underlying client (after switching provider in Settings, say). */
    fun replaceClient(newClient: OpenMultisportClient) {
        ticker?.cancel()
        ticker = null
        memberPhotoSignature = null
        _memberPhotoAwaitingApproval.value = false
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
        refreshOtherAccounts()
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

    suspend fun confirmSmsCode(phoneNumber: String, code: Int): String {
        val result = client.setupConfirmSms(phoneNumber, code, _facts.value.installationId)
        // The account will answer for this device now.
        if (result == "OK") loadNow(forceRefresh = true)
        return result
    }

    /** The photo record then the card move, in the order the core defines. */
    suspend fun finishSetup(photo: Bitmap?, submitPhoto: Boolean): CardSetupOutcome {
        val outcome = client.finishCardSetup(_facts.value.installationId, submitPhoto && photo != null)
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

    // ── Local cards ───────────────────────────────────────────────────

    fun saveLocalCard(card: LocalCard) {
        CoreEnvironment.localCards(app).save(card)
        _localCards.value = CoreEnvironment.localCards(app).list()
        link.sendWallet()
    }

    fun deleteLocalCard(id: String) {
        CoreEnvironment.localCards(app).delete(id)
        _localCards.value = CoreEnvironment.localCards(app).list()
        link.sendWallet()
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
        if (choice == CoreEnvironment.providerChoice(app)) return
        CoreEnvironment.setProviderChoice(app, choice)
        replaceClient(CoreEnvironment.rebuildClient(app))
        load()
        // The account card's type is part of what the watch is told.
        link.sendWallet()
    }

    /**
     * A card type's backend. Changing the one in use rebuilds the client onto
     * the other server and loads whatever account is kept there.
     */
    fun setBackend(type: ProviderChoice, backend: CardBackend) {
        if (CoreEnvironment.backend(app, type) == backend) return
        CoreEnvironment.setBackend(app, type, backend)
        if (type == CoreEnvironment.providerChoice(app)) {
            replaceClient(CoreEnvironment.rebuildClient(app))
            load(forceRefresh = true)
            link.sendWallet()
        } else {
            publishFacts()
        }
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
                if (!client.isSignedIn || facts.needsCardSetup || _code.value == null) continue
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
        if (syncWatch) link.reconcile(snapshot)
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
            isDeviceSuperseded = superseded,
            supersededByDeviceId = client.readDeviceBinding().supersededByInstallationId,
            needsCardSetup = needsSetup,
            isCardUnregistered = unregistered,
            isRegisteredElsewhere = elsewhere,
            isPhotoRejected = photo == PhotoVerificationStatus.REJECTED,
            isPhotoUnvalidated = photo == PhotoVerificationStatus.REJECTED ||
                photo == PhotoVerificationStatus.UNVERIFIED ||
                photo == PhotoVerificationStatus.REVERIFICATION,
            registeredInstallationId = credential?.let { client.credentialDeviceId(it) }
                ?: client.readDeviceBinding().installationId,
            bindingInstallationId = client.readDeviceBinding().installationId,
            setupPhoneNumber = client.setupPhoneNumber,
            isLiveCode = when (credential) {
                is CheckInCredential.Multisport -> true
                is CheckInCredential.MaxFitness -> true
                is CheckInCredential.Rotating -> credential.periodSeconds <= 2
                else -> false
            },
            accountId = snapshot?.member?.id ?: snapshot?.card?.id,
            loginDeviceMode = CoreEnvironment.loginDeviceMode(app),
            providerId = client.providerId,
            installationId = CoreEnvironment.deviceId(app),
            isReviewMode = CoreEnvironment.isReviewMode(app),
            providerChoice = CoreEnvironment.providerChoice(app),
            backends = ProviderChoice.entries.associateWith { CoreEnvironment.backend(app, it) },
        )
    }
}
