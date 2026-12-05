package app.openmultisport.core.model

import kotlinx.serialization.Serializable

/**
 * What the phone last told its watches about the card.
 *
 * The card always stays on the phone and every watch mirrors it. [WATCH] only
 * exists so a 1.2 record, from when a card could be handed to one watch, still
 * decodes; [app.openmultisport.core.OpenMultisportClient.readTransferState] migrates it to [PHONE].
 */
@Serializable
enum class CardLocation { PHONE, WATCH, REVOKED }

/**
 * The stamp on the phone's custody record.
 *
 * The watch cannot trust arrival order: a retained sync written before a
 * "card elsewhere" can be delivered after it. So every instruction carries the
 * phone's stamp, and the watch ignores any stamp older than one it applied.
 * Fields 1.2 wrote here (the transfer time, the holding watch) are ignored on
 * decode.
 */
@Serializable
data class CardTransferState(
    val location: CardLocation = CardLocation.PHONE,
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
    val installationId: String? = null,
    val boundAtMillis: Long? = null,
    /** Set when the server first reported a different device, and which one. */
    val supersededAtMillis: Long? = null,
    val supersededByInstallationId: String? = null,
) {
    val isSuperseded: Boolean get() = supersededAtMillis != null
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
