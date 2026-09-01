package app.openmultisport.android

import android.content.Context
import android.os.Build
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.SystemClock
import app.openmultisport.core.model.DeviceInfo
import app.openmultisport.core.net.ApiClient
import app.openmultisport.core.provider.SportsProvider
import app.openmultisport.core.provider.demo.DemoProvider
import app.openmultisport.core.provider.multisport.MultisportEndpoints
import app.openmultisport.core.provider.multisport.MultisportProvider
import app.openmultisport.core.store.AndroidKeystoreSecureStore
import java.util.UUID

/**
 * Chooses the provider. The demo one is the default so the app runs end to end
 * before the real API has been captured - see docs/SNIFFING.md.
 */
enum class ProviderChoice(val displayName: String) {
    DEMO("Demo"),
    MULTISPORT("MultiSport"),
}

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

object CoreEnvironment {

    fun providerChoice(context: Context): ProviderChoice {
        val stored = prefs(context).getString(KEY_PROVIDER, null)
        return ProviderChoice.entries.firstOrNull { it.name == stored } ?: ProviderChoice.DEMO
    }

    fun setProviderChoice(context: Context, choice: ProviderChoice) {
        prefs(context).edit().putString(KEY_PROVIDER, choice.name).apply()
    }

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
     */
    fun deviceId(context: Context): String {
        val prefs = prefs(context)
        prefs.getString(KEY_DEVICE_ID, null)?.let { return it }
        val generated = UUID.randomUUID().toString()
        prefs.edit().putString(KEY_DEVICE_ID, generated).apply()
        return generated
    }

    /**
     * Whether the developer controls are shown.
     *
     * Behind a door because what is in there is not cosmetic: switching the
     * backend, flipping the login device id to copy - which makes two devices
     * show the same code, something the real app never does - and re-running
     * card setup, which sends a real SMS and moves the real card. Sticky once
     * found, because making someone tap ten times twice is a joke that stops
     * being funny immediately.
     */
    fun developerMode(context: Context): Boolean =
        prefs(context).getBoolean(KEY_DEVELOPER, false)

    fun setDeveloperMode(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_DEVELOPER, enabled).apply()
    }

    /** Forgets this install's id, so the next login mints a fresh one. */
    fun clearDeviceId(context: Context) {
        prefs(context).edit().remove(KEY_DEVICE_ID).apply()
    }

    /** What the SMS registration calls tell the server about this phone. */
    fun deviceInfo(): DeviceInfo = DeviceInfo(
        phoneName = Build.MODEL ?: "Android",
        osVersionNumber = Build.VERSION.RELEASE ?: Build.VERSION.SDK_INT.toString(),
        phoneBrand = Build.MANUFACTURER ?: "Android",
        phoneModel = Build.MODEL ?: "Android",
    )

    fun createClient(context: Context): OpenMultisportClient {
        val deviceId = deviceId(context)
        val provider: SportsProvider = when (providerChoice(context)) {
            ProviderChoice.DEMO -> DemoProvider(SystemClock, deviceId)
            ProviderChoice.MULTISPORT -> {
                val endpoints = MultisportEndpoints.CZ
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
        }
        return OpenMultisportClient(
            provider = provider,
            secureStore = AndroidKeystoreSecureStore(context),
            clock = SystemClock,
            // Non-null only in generate mode: the client then treats the card as
            // live here alone, and prompts for setup otherwise.
            localInstallationId = deviceId.takeIf {
                loginDeviceMode(context) == LoginDeviceMode.GENERATE
            },
            deviceInfo = deviceInfo(),
        )
    }

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private const val PREFS = "open_multisport"
    private const val KEY_PROVIDER = "provider"
    private const val KEY_DEVICE_ID = "device_id"
    private const val KEY_DEVICE_MODE = "login_device_mode"
    private const val KEY_DEVELOPER = "developer_mode"
}
