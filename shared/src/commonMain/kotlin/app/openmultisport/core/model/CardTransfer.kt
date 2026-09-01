package app.openmultisport.core.model

import kotlinx.serialization.Serializable

@Serializable
enum class CardLocation { PHONE, WATCH, REVOKED }

@Serializable
data class CardTransferState(
    val location: CardLocation = CardLocation.PHONE,
    val transferredAtMillis: Long? = null,
    val lastWatchContactMillis: Long? = null,
)
