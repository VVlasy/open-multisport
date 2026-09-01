package app.openmultisport.core.model

import kotlinx.serialization.Serializable

@Serializable
enum class NotificationIcon { BENEFIT, DISCOUNT, PIN, CARD, STAR, UNKNOWN }

@Serializable
enum class NotificationStatus { UNSEEN, SEEN, READ, UNKNOWN }

@Serializable
data class Notification(
    val id: Int,
    val title: String,
    val content: String? = null,
    val link: String? = null,
    val campaignLabel: String? = null,
    val scheduledDate: String? = null,
    val icon: NotificationIcon = NotificationIcon.UNKNOWN,
    val status: NotificationStatus = NotificationStatus.UNSEEN,
)

data class NotificationConsents(
    val marketing: Boolean,
    val system: Boolean,
)
