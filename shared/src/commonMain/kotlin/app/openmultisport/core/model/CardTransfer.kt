package app.openmultisport.core.model

import kotlinx.serialization.Serializable

@Serializable
enum class CardLocation { PHONE, WATCH, REVOKED }

@Serializable
data class CardTransferState(
    val location: CardLocation = CardLocation.PHONE,
    val transferredAtMillis: Long? = null,
    val lastWatchContactMillis: Long? = null,
    /**
     * Which Apple Watch is holding the card.
     *
     * An iPhone can be paired with several watches, and WatchConnectivity talks
     * to whichever is active without saying which that is. Without pinning the
     * holder, switching watches would hand the card to the new one silently and
     * leave two watches believing they hold it.
     */
    val watchDeviceId: String? = null,
    /**
     * Which kind of watch holds the card - Apple, Wear OS or Garmin - so the
     * phone knows which link to speak over for the attestation, the reclaim
     * and the revoke. Null for custody recorded before kinds existed, which
     * every caller reads as "the platform's own watch".
     */
    val watchKind: app.openmultisport.core.sync.WatchKind? = null,
    /**
     * When custody last changed, as decided by the phone.
     *
     * The watch cannot trust arrival order: an application context set before a
     * transfer can still be *delivered* after it, because the context is a
     * single retained slot handed over whenever the watch next wakes. So every
     * custody instruction is stamped, and the watch ignores any stamp older
     * than the one it has already applied.
     */
    val custodyChangedAtMillis: Long? = null,
)

/**
 * Which virtual-access device this install believes it is.
 *
 * The phone and the watch are one device as far as the provider is concerned:
 * they share a single `currentVAPhoneInstallationId`, and every code either of
 * them draws is derived from it. So the binding belongs to the pair, not to
 * either one - and when the card is activated somewhere else, the server starts
 * reporting a different id and *both* of them are the old device.
 *
 * The provider itself would not stop us: it hands out whatever id is current,
 * and codes built from it are accepted, so an app that blindly followed the
 * server would keep working on a phone the member has already replaced. This
 * record is what lets the app decline to do that.
 */
@Serializable
data class DeviceBinding(
    /**
     * The bound id in clear, while this phone holds it. Null once the id has
     * been handed to a watch: the record must not keep what the phone was
     * meant to give up, so from then on [fingerprint] is the binding.
     */
    val installationId: String? = null,
    /** SHA-256 of the bound id. Always present once bound; the comparisons use this. */
    val fingerprint: String? = null,
    val boundAtMillis: Long? = null,
    /** Set when the server first reported a different device, and which one. */
    val supersededAtMillis: Long? = null,
    /**
     * The device that took over: its id in clear when this phone was allowed
     * to see one, its fingerprint when the card was out on the watch at the
     * time and the phone kept no installation id at all. A screen can only
     * ever show either as an opaque string, so nothing is lost.
     */
    val supersededByInstallationId: String? = null,
) {
    val isSuperseded: Boolean get() = supersededAtMillis != null

    /** Whether [candidate] is the device this binding names, by fingerprint. */
    fun isBoundTo(candidateFingerprint: String?): Boolean =
        DeviceFingerprint.equal(effectiveFingerprint, candidateFingerprint)

    /** The fingerprint, derived from the id for records written before it was stored. */
    val effectiveFingerprint: String?
        get() = fingerprint ?: installationId?.let(DeviceFingerprint::of)
}

/** What [app.openmultisport.core.OpenMultisportClient.reconcileDeviceBinding] found. */
enum class DeviceBindingChange {
    /** Still the device we were bound to, or the card has no device binding. */
    UNCHANGED,

    /** First sight of a device id, or the registration came back to us. */
    ADOPTED,

    /** The card is now registered to a different device. This pair is retired. */
    SUPERSEDED,
}
