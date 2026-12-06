package app.openmultisport.android

import app.openmultisport.core.debug.ApiTrace
import app.openmultisport.core.model.SnapshotCodec
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.store.StoreKeys
import android.content.Context
import android.os.Build
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.SystemClock
import app.openmultisport.core.cards.LocalCardStore
import app.openmultisport.core.model.DeviceInfo
import app.openmultisport.core.net.ApiClient
import app.openmultisport.core.provider.SportsProvider
import app.openmultisport.core.provider.demo.DemoBackend
import app.openmultisport.core.provider.demo.DemoMaxFitnessProvider
import app.openmultisport.core.provider.demo.DemoProvider
import app.openmultisport.core.provider.maxfitness.MaxFitnessProvider
import app.openmultisport.core.provider.multisport.MultisportEndpoints
import app.openmultisport.core.provider.multisport.MultisportProvider
import app.openmultisport.core.provider.multisport.MultisportRegion
import app.openmultisport.core.store.AndroidKeystoreSecureStore
import app.openmultisport.core.store.ProviderStorage
import app.openmultisport.android.cards.CardTypes
import java.io.File
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.util.UUID

/**
 * The account services a card can come from - one card type each. Whether a
 * type talks to its real server or to the built-in demo is a separate,
 * per-type developer setting: see [CardBackend].
 */
enum class ProviderChoice(val displayName: String) {
    MULTISPORT("MultiSport"),
    MAXFITNESS("Max Fitness"),
    ;

    /**
     * True when adding this card needs a region picked first: MultiSport's API
     * paths carry a country, while Max Fitness and Demo have none and sign in
     * directly.
     */
    val needsRegion: Boolean get() = this == MULTISPORT
}

/**
 * Which server a card type talks to: its own, or the demo built into the app,
 * which plays every state the real one can put the app in.
 */
enum class CardBackend { LIVE, DEMO }

/**
 * Which device id a login uses.
 *
 * [GENERATE] is the default on both platforms: this install mints its own id
 * and the card is live here only once setup has claimed it, which is how the
 * official app behaves - one device at a time. [COPY] reuses whichever id the
 * card is already registered to, so a code appears at once and nothing on the
 * server changes; two devices then show the same code, which the real app
 * never does.
 */
enum class LoginDeviceMode(val displayName: String) {
    GENERATE("Generate new"),
    COPY("Copy from server"),
}

/**
 * Chooses the provider and builds the one client the process uses.
 *
 * Sharing the client is what lets the app work with no UI on screen: the Data
 * Layer launches the app in the background to deliver a watch's message, and
 * that launch builds no Activity, so there is no view model to ask. The link
 * reaches for this instead, and when the UI is up both look at the same
 * session, server-time offset and cached snapshot rather than two clients
 * quietly disagreeing.
 */
object CoreEnvironment {

    private const val PREFS = "open_multisport"
    private const val KEY_PROVIDER = "provider"
    private const val KEY_REGION = "region"
    private const val KEY_DEVICE_ID = "device_id"
    private const val KEY_DEVICE_MODE = "login_device_mode"
    private const val KEY_DEVELOPER = "developer_mode"
    private const val KEY_INTRO_DONE = "permissions_intro_done"
    private const val KEY_WELCOME_PREVIEW = "welcome_preview"
    private const val KEY_BRIGHTNESS = "card_full_brightness"
    private const val KEY_REVIEW_MODE = "review_mode"

    /**
     * The credentials App Review signs in with. Entering exactly these on the
     * sign-in screen quietly switches the app to its own Demo backend, so a
     * reviewer can walk the entire flow - SMS, photo, the card on the watch -
     * without a real membership account or a real SMS.
     */
    const val REVIEW_EMAIL = "appreview@openmultisport.app"
    const val REVIEW_PASSWORD = "Turnstile-9241"

    fun isReviewLogin(email: String, password: String): Boolean =
        email.equals(REVIEW_EMAIL, ignoreCase = true) && password == REVIEW_PASSWORD

    /**
     * True while the app is standing in the Demo backend for App Review.
     *
     * It is Demo underneath, but must not *look* like the developer demo: no
     * "the code is 123456" hints, no demo callouts.
     */
    fun isReviewMode(context: Context): Boolean = prefs(context).getBoolean(KEY_REVIEW_MODE, false)

    fun setReviewMode(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_REVIEW_MODE, enabled).apply()
    }

    /** The account card in use: one account at a time for now. */
    fun providerChoice(context: Context): ProviderChoice {
        val stored = prefs(context).getString(KEY_PROVIDER, null)
        ProviderChoice.entries.firstOrNull { it.name == stored }?.let { return it }
        // "DEMO" was a provider of its own before the backend became a
        // per-type setting: it was MultiSport-shaped, so it becomes MultiSport
        // on the demo backend, keeping its signed-in account.
        if (stored == "DEMO") {
            setProviderChoice(context, ProviderChoice.MULTISPORT)
            setBackend(context, ProviderChoice.MULTISPORT, CardBackend.DEMO)
        }
        return ProviderChoice.MULTISPORT
    }

    /**
     * Live or demo, per card type, so MultiSport can stay on the demo while
     * Max Fitness talks to its real server, say. Live unless changed in the
     * developer settings.
     */
    fun backend(context: Context, type: ProviderChoice): CardBackend {
        val stored = prefs(context).getString("backend.${type.name}", null)
        return CardBackend.entries.firstOrNull { it.name == stored } ?: CardBackend.LIVE
    }

    fun setBackend(context: Context, type: ProviderChoice, backend: CardBackend) {
        prefs(context).edit().putString("backend.${type.name}", backend.name).apply()
    }

    /** The account card in use is on the demo backend. */
    fun isDemo(context: Context): Boolean = backend(context, providerChoice(context)) == CardBackend.DEMO

    /**
     * Where a type's account is kept, per backend, so a demo sign-in sits
     * beside the real one and switching back finds the real one still there.
     * MultiSport's demo keeps "demo", the namespace the demo had as a
     * provider of its own.
     */
    fun storageId(type: ProviderChoice, backend: CardBackend): String {
        val id = CardTypes.account(type).id
        return when (backend) {
            CardBackend.LIVE -> id
            CardBackend.DEMO -> if (type == ProviderChoice.MULTISPORT) "demo" else "$id-demo"
        }
    }

    /**
     * True once the store keeps each account under its own namespace - see
     * ProviderStorage. Until the one-time move has happened there is a single
     * account in the old, shared layout, and opening another type would move
     * that account under it - so no second account is offered until this holds.
     */
    fun keepsAccountsApart(context: Context): Boolean =
        AndroidKeystoreSecureStore(context.applicationContext).read(ProviderStorage.LAYOUT_KEY) == ProviderStorage.LAYOUT_PER_PROVIDER

    /** Whether a type has an account signed in on its current backend, read from its own namespace. */
    fun isSignedIn(context: Context, type: ProviderChoice): Boolean =
        AndroidKeystoreSecureStore(context.applicationContext)
            .read(ProviderStorage.scopedKey(storageId(type, backend(context, type)), StoreKeys.SESSION)) != null

    /** The card a type's account last showed, cached in its own namespace. */
    fun storedSnapshot(context: Context, type: ProviderChoice): CardSnapshot? =
        AndroidKeystoreSecureStore(context.applicationContext)
            .read(ProviderStorage.scopedKey(storageId(type, backend(context, type)), StoreKeys.SNAPSHOT))
            ?.let { SnapshotCodec.decode(it) }

    /** Every namespace any type's account can be kept under. */
    val allStorageIds: List<String>
        get() = ProviderChoice.entries.flatMap { type -> CardBackend.entries.map { storageId(type, it) } }

    fun setProviderChoice(context: Context, choice: ProviderChoice) {
        prefs(context).edit().putString(KEY_PROVIDER, choice.name).apply()
    }

    /**
     * The MultiSport region (country) the user picked. Null until first launch.
     *
     * It sets the `country`/`lang` path segments and the login `country_code`,
     * so it must match the account's country.
     */
    fun region(context: Context): String? = prefs(context).getString(KEY_REGION, null)

    fun setRegion(context: Context, code: String) {
        prefs(context).edit().putString(KEY_REGION, code).apply()
    }

    fun hasSelectedRegion(context: Context): Boolean = region(context) != null

    /** The regions the app supports, from the shared core (single source). */
    val regions: List<MultisportRegion> get() = MultisportEndpoints.REGIONS

    fun currentRegion(context: Context): MultisportRegion? =
        region(context)?.let { code -> regions.firstOrNull { it.code == code } }

    fun loginDeviceMode(context: Context): LoginDeviceMode {
        val stored = prefs(context).getString(KEY_DEVICE_MODE, null)
        return LoginDeviceMode.entries.firstOrNull { it.name == stored } ?: LoginDeviceMode.GENERATE
    }

    fun setLoginDeviceMode(context: Context, mode: LoginDeviceMode) {
        prefs(context).edit().putString(KEY_DEVICE_MODE, mode.name).apply()
    }

    /**
     * A stable per-install identifier - this device's stand-in for the official
     * app's `AppInstallationId`. Minted once and kept until sign-out.
     *
     * Lowercase, to match .NET's canonical GUID form: the app compares it
     * against the server's `currentVAPhoneInstallationId` by string equality.
     */
    fun deviceId(context: Context): String {
        val prefs = prefs(context)
        prefs.getString(KEY_DEVICE_ID, null)?.let { return it.lowercase() }
        val generated = UUID.randomUUID().toString().lowercase()
        prefs.edit().putString(KEY_DEVICE_ID, generated).apply()
        return generated
    }

    /** Forgets this install's id, so the next login mints a fresh one. */
    fun clearDeviceId(context: Context) {
        prefs(context).edit().remove(KEY_DEVICE_ID).apply()
    }

    /**
     * Whether the developer controls are shown.
     *
     * Behind a door because what is in there is not cosmetic: switching the
     * backend, flipping the login device id to copy - which makes two devices
     * show the same code - and re-running card setup, which sends a real SMS
     * and moves the real card. Sticky once found.
     */
    /**
     * Whether the start-up screen about location and notifications has been
     * seen (see PermissionsIntro). A flow, so the developer setting that
     * shows it again is acted on at once.
     */
    fun permissionsIntroDone(context: Context): StateFlow<Boolean> =
        introDone ?: MutableStateFlow(prefs(context).getBoolean(KEY_INTRO_DONE, false)).also { introDone = it }

    fun setPermissionsIntroDone(context: Context, done: Boolean) {
        prefs(context).edit().putBoolean(KEY_INTRO_DONE, done).apply()
        (permissionsIntroDone(context) as MutableStateFlow).value = done
    }

    private var introDone: MutableStateFlow<Boolean>? = null

    /**
     * A developer's look at the first screen with the wallet left as it is.
     * Ends by the screen's own button, or when a card is added from it.
     */
    fun welcomePreview(context: Context): StateFlow<Boolean> =
        welcomePreviewOn ?: MutableStateFlow(prefs(context).getBoolean(KEY_WELCOME_PREVIEW, false)).also { welcomePreviewOn = it }

    fun setWelcomePreview(context: Context, on: Boolean) {
        prefs(context).edit().putBoolean(KEY_WELCOME_PREVIEW, on).apply()
        (welcomePreview(context) as MutableStateFlow).value = on
    }

    private var welcomePreviewOn: MutableStateFlow<Boolean>? = null

    fun developerMode(context: Context): Boolean = prefs(context).getBoolean(KEY_DEVELOPER, false)

    fun setDeveloperMode(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_DEVELOPER, enabled).apply()
        ApiTrace.enabled = enabled
    }

    /** Server calls are noted for the debug report only while the developer settings are on. */
    fun syncTracing(context: Context) {
        ApiTrace.enabled = developerMode(context)
    }

    /** Full brightness while the code is on screen. On by default. */
    fun cardFullBrightness(context: Context): Boolean = prefs(context).getBoolean(KEY_BRIGHTNESS, true)

    fun setCardFullBrightness(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_BRIGHTNESS, enabled).apply()
    }

    /**
     * What the SMS registration calls tell the server about this phone.
     *
     * The official app sends the real make, model and OS, and the account's
     * device list is what a member reads to recognise their own phones - so
     * sending a placeholder would put a stranger in that list.
     */
    fun deviceInfo(): DeviceInfo = DeviceInfo(
        phoneName = Build.MODEL ?: "Android",
        osVersionNumber = Build.VERSION.RELEASE ?: Build.VERSION.SDK_INT.toString(),
        phoneBrand = Build.MANUFACTURER ?: "Android",
        phoneModel = Build.MODEL ?: "Android",
    )

    fun endpoints(context: Context): MultisportEndpoints =
        MultisportEndpoints.forCountry(region(context) ?: "cz")

    /**
     * The person's own cards, in the same keystore-backed store as the
     * session. Cheap to build, and stateless: every screen reads the list
     * fresh, which is right for something that changes a few times a year.
     */
    fun localCards(context: Context): LocalCardStore =
        LocalCardStore(AndroidKeystoreSecureStore(context.applicationContext))

    @Volatile
    private var cachedClient: OpenMultisportClient? = null

    /** The one client for the process. */
    fun client(context: Context): OpenMultisportClient {
        cachedClient?.let { return it }
        synchronized(this) {
            cachedClient?.let { return it }
            return makeClient(context).also { cachedClient = it }
        }
    }

    /** Rebuilds the shared client - after switching provider or region, say. */
    fun rebuildClient(context: Context): OpenMultisportClient = synchronized(this) {
        makeClient(context).also { cachedClient = it }
    }

    /**
     * The service behind a card type, on the backend chosen for it - Live or
     * Demo. The live account's client is built on it; a map asks any type's
     * for its places, which need no account.
     */
    fun sportsProvider(context: Context, type: ProviderChoice): SportsProvider {
        val app = context.applicationContext
        // Each type's demo plays an account shaped like the real one:
        // MultiSport's with SMS setup, photo and device binding, Max Fitness's
        // with just a member id and its encrypted code.
        if (backend(app, type) == CardBackend.DEMO) {
            return when (type) {
                ProviderChoice.MULTISPORT -> DemoProvider(SystemClock, deviceId(app))
                ProviderChoice.MAXFITNESS -> DemoMaxFitnessProvider(SystemClock)
            }
        }
        return when (type) {
            ProviderChoice.MULTISPORT -> {
                val endpoints = endpoints(app)
                MultisportProvider(
                    endpoints = endpoints,
                    api = ApiClient(
                        baseUrl = endpoints.baseUrl,
                        userAgent = endpoints.userAgent,
                        staticHeaders = endpoints.staticHeaders,
                    ),
                    clock = SystemClock,
                )
            }
            ProviderChoice.MAXFITNESS -> MaxFitnessProvider()
        }
    }

    private fun makeClient(context: Context): OpenMultisportClient {
        val app = context.applicationContext
        val deviceId = deviceId(app)
        val choice = providerChoice(app)
        val backend = backend(app, choice)
        val provider = sportsProvider(app, choice)
        val keystore = AndroidKeystoreSecureStore(app)
        // The demo's "server side" lives in the same store, attached here so a
        // demo registration survives a relaunch the way a real one does.
        DemoBackend.attach(keystore)
        // Each provider's account under its own keys, so another service's
        // sign-in can sit beside this one. Opening it moves the single-account
        // layout of 1.2 and 1.3 under the selected provider, once - see
        // ProviderStorage - before the client reads anything.
        val store = ProviderStorage.open(keystore, storageId(choice, backend))
        return OpenMultisportClient(
            provider = provider,
            secureStore = store,
            clock = SystemClock,
            // Non-null only in generate mode: the client then treats the card as
            // live here alone, and prompts for setup otherwise.
            localInstallationId = deviceId.takeIf { loginDeviceMode(app) == LoginDeviceMode.GENERATE },
            deviceInfo = deviceInfo(),
        )
    }

    /**
     * Everything a delete-and-reinstall would remove, removed. The caller
     * exits the process afterwards; a next launch is then indistinguishable
     * from a first one. The server is not touched.
     */
    fun resetToFactory(context: Context) {
        val app = context.applicationContext
        val store = AndroidKeystoreSecureStore(app)
        // Both storage layouts, every provider - see ProviderStorage.
        for (key in ProviderStorage.allKeys(allStorageIds)) {
            store.delete(key)
        }
        synchronized(this) { cachedClient = null }
        for (name in listOf(PREFS, "open_multisport_secure", "open_multisport_wear", "open_multisport_language", "open_multisport_theme")) {
            app.deleteSharedPreferences(name)
        }
        for (directory in listOf(app.filesDir, app.cacheDir)) {
            directory?.listFiles()?.forEach { File(it.path).deleteRecursively() }
        }
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
