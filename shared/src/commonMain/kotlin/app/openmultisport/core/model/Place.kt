package app.openmultisport.core.model

import kotlinx.serialization.Serializable

/**
 * Somewhere a card gets you in: a gym, a pool, a studio.
 *
 * Every card type offers its places in this one shape - a partner network of
 * thousands, a chain's few dozen gyms - so a map, a list or a "were you there"
 * check is written once for all of them. What a service does not say stays
 * null: MultiSport's map feed has coordinates but no names until a place is
 * asked for on its own ([detailed] false), Max Fitness has names and street
 * addresses but no coordinates, which the app looks up on the device.
 */
@Serializable
data class Place(
    /** Unique within its service. */
    val id: String,
    /** The service's id, as `SportsProvider.id`: which card it belongs to. */
    val providerId: String,
    val name: String? = null,
    val street: String? = null,
    val city: String? = null,
    val zip: String? = null,
    val latitude: Double? = null,
    val longitude: Double? = null,
    val phone: String? = null,
    val website: String? = null,
    val photoUrl: String? = null,
    /** A line about the place from the service: what it offers. */
    val note: String? = null,
    /** False while only the map feed's fields are known - see [SportsProvider.loadPlace]. */
    val detailed: Boolean = true,
) {
    val hasCoordinates: Boolean get() = latitude != null && longitude != null

    /** The address on one line, for a geocoder or a label. */
    val addressLine: String?
        get() = listOfNotNull(street, listOfNotNull(zip, city).joinToString(" ").ifBlank { null })
            .joinToString(", ")
            .ifBlank { null }
}
