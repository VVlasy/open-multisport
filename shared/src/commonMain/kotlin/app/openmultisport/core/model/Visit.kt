package app.openmultisport.core.model

import kotlinx.serialization.Serializable

@Serializable
enum class VisitStatus { ACCEPTED, REJECTED, PENDING, UNKNOWN }

@Serializable
data class Visit(
    val id: String,
    val facilityName: String,
    val facilityCity: String? = null,
    val enteredAtMillis: Long,
    val serviceName: String? = null,
    val status: VisitStatus = VisitStatus.UNKNOWN,
)

/** Entries used against whatever the plan allows in the current period. */
@Serializable
data class UsageSummary(
    val periodStartMillis: Long? = null,
    val periodEndMillis: Long? = null,
    val visitsUsed: Int = 0,
    /** Null when the plan is unlimited or the limit is not exposed. */
    val visitsAllowed: Int? = null,
) {
    val visitsRemaining: Int?
        get() = visitsAllowed?.let { (it - visitsUsed).coerceAtLeast(0) }

    val isUnlimited: Boolean get() = visitsAllowed == null
}
