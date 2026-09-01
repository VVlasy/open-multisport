package app.openmultisport.android

import android.content.Context
import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.SystemClock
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

object CoreEnvironment {

    fun providerChoice(context: Context): ProviderChoice {
        val stored = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_PROVIDER, null)
        return ProviderChoice.entries.firstOrNull { it.name == stored } ?: ProviderChoice.DEMO
    }

    fun setProviderChoice(context: Context, choice: ProviderChoice) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(KEY_PROVIDER, choice.name).apply()
    }

    /**
     * A stable per-install identifier, for APIs that bind a card to a device.
     *
     * Note: this is not yet passed to the client as `localInstallationId`. The
     * SMS card-setup flow that claims the card for a generated id only exists
     * on iOS so far, and a phone that can be locked out of its card with no way
     * to claim it back is worse than one that reads the registered device. So
     * Android stays in "copy" mode until it has the setup screen too.
     */
    fun deviceId(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.getString(KEY_DEVICE_ID, null)?.let { return it }
        val generated = UUID.randomUUID().toString()
        prefs.edit().putString(KEY_DEVICE_ID, generated).apply()
        return generated
    }

    fun createClient(context: Context): OpenMultisportClient {
        val provider: SportsProvider = when (providerChoice(context)) {
            ProviderChoice.DEMO -> DemoProvider(SystemClock, deviceId(context))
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
        )
    }

    private const val PREFS = "open_multisport"
    private const val KEY_PROVIDER = "provider"
    private const val KEY_DEVICE_ID = "device_id"
}
