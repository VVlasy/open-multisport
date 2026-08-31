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

    fun createClient(context: Context): OpenMultisportClient {
        val provider: SportsProvider = when (providerChoice(context)) {
            ProviderChoice.DEMO -> DemoProvider(SystemClock)
            ProviderChoice.MULTISPORT -> {
                val endpoints = MultisportEndpoints.NOT_YET_CAPTURED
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
}
