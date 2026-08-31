package app.openmultisport.core.model

import kotlinx.serialization.Serializable

/**
 * Sign-in credentials held so a session can be renewed without prompting.
 *
 * This exists only because the MultiSport password grant returns no refresh
 * token: once the hour-long access token expires, the sole way back is to send
 * the username and password again. The official app takes the same approach
 * (`ApiClient.LoginAndSaveCredentials` stores them and replays the grant), so
 * matching it is what makes the app usable rather than re-prompting hourly.
 *
 * These are written to the platform keystore - iOS Keychain, Android Keystore -
 * alongside the access token, never to preferences or the snapshot, and they are
 * deleted on sign-out. A provider that issues a refresh token should not store
 * them at all: see `ProviderCapabilities.sessionRefresh`.
 */
@Serializable
data class StoredCredentials(
    val identifier: String,
    val secret: String,
    val deviceId: String? = null,
)
