package app.openmultisport.core.model

import kotlinx.serialization.Serializable

@Serializable
data class Member(
    val id: String,
    val firstName: String? = null,
    val lastName: String? = null,
) {
    val displayName: String
        get() = listOfNotNull(firstName, lastName).joinToString(" ").ifBlank { id }
}

/** Whatever the provider needs to authenticate later calls. */
@Serializable
data class Session(
    val accessToken: String,
    val refreshToken: String? = null,
    val expiresAtMillis: Long? = null,
    /** Provider-specific extras (device id, cookie jar, member id, ...). */
    val extras: Map<String, String> = emptyMap(),
) {
    fun isExpired(nowMillis: Long, skewSeconds: Int = 30): Boolean {
        val expiry = expiresAtMillis ?: return false
        return nowMillis >= expiry - skewSeconds * 1000L
    }
}
