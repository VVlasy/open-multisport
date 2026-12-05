package app.openmultisport.core.model

import app.openmultisport.core.code.Sha256
import app.openmultisport.core.code.hexOf
import kotlinx.serialization.Serializable

/**
 * How a phone decides which virtual-access device it is.
 *
 * [GENERATE] is what the official app does: the install mints an id of its
 * own, registers it, and the card is live here only while the server points
 * at exactly that id. [COPY] impersonates whichever id the server reports -
 * a developer tool, since it puts the same code on two devices.
 */
enum class DeviceIdentityMode { GENERATE, COPY }

/** Which device physically holds the installation id. */
enum class InstallationHolder { PHONE, WATCH }

/**
 * The installation id this phone minted, and where it is.
 *
 * The id is the whole credential: a MultiSport visit code is the id XORed
 * with the clock, so whoever holds the id can mint codes. Handing the card to
 * a watch therefore hands the id over, and the phone keeps only its
 * [fingerprint] - enough to notice the server's registration drifting away
 * from the pair, not enough to draw a code. The id comes back only through a
 * reclaim the watch answers, and is lost with a watch that never does.
 */
@Serializable
data class DeviceIdentity(
    /** The id, while this phone holds it. Null once it has gone to a watch. */
    val installationId: String? = null,
    /** SHA-256 of the id, kept for the whole life of the registration. */
    val fingerprint: String? = null,
    val holder: InstallationHolder = InstallationHolder.PHONE,
    val mintedAtMillis: Long? = null,
    val handedOffAtMillis: Long? = null,
) {
    val isHeldHere: Boolean get() = installationId != null

    val isOnWatch: Boolean get() = holder == InstallationHolder.WATCH && fingerprint != null

    /** True once an id has been minted, wherever it is now. */
    val exists: Boolean get() = installationId != null || fingerprint != null

    /** The same identity with the id handed to the watch and only the fingerprint kept. */
    fun handedToWatch(nowMillis: Long): DeviceIdentity = DeviceIdentity(
        installationId = null,
        fingerprint = fingerprint ?: installationId?.let(DeviceFingerprint::of),
        holder = InstallationHolder.WATCH,
        mintedAtMillis = mintedAtMillis,
        handedOffAtMillis = nowMillis,
    )

    companion object {
        fun held(installationId: String, nowMillis: Long): DeviceIdentity {
            val canonical = DeviceFingerprint.canonical(installationId)
            return DeviceIdentity(
                installationId = canonical,
                fingerprint = DeviceFingerprint.of(canonical),
                holder = InstallationHolder.PHONE,
                mintedAtMillis = nowMillis,
            )
        }
    }
}

/**
 * A one-way stand-in for an installation id.
 *
 * Plain SHA-256 over the canonical (lowercase, trimmed) GUID text. A GUID
 * carries 122 random bits, so the digest cannot be inverted or searched, and
 * two devices computing it from the same id agree byte for byte - which is
 * what lets a phone that no longer holds the id, and a watch that cannot
 * reach the server, both answer "is the registration still ours?".
 */
object DeviceFingerprint {

    /** The spelling both sides hash: .NET's canonical lowercase GUID. */
    fun canonical(installationId: String): String = installationId.trim().lowercase()

    fun of(installationId: String): String =
        hexOf(Sha256.digest(canonical(installationId).encodeToByteArray()))

    /** Whether [installationId] is the id behind [fingerprint]. False when either is missing. */
    fun matches(fingerprint: String?, installationId: String?): Boolean {
        if (fingerprint == null || installationId == null) return false
        return equal(fingerprint, of(installationId))
    }

    /** Hex digests compared without regard to case. False when either is missing. */
    fun equal(a: String?, b: String?): Boolean =
        a != null && b != null && a.equals(b, ignoreCase = true)
}

/**
 * What the phone tells a watch holding the card, in place of the card: the
 * fingerprint of the id the server currently reports, and when the phone
 * last asked. See `WatchSync.encodeAttest` and `WatchLease`.
 */
data class WatchAttestation(
    val fingerprint: String,
    val verifiedAtMillis: Long,
)
