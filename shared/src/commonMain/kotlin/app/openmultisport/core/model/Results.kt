package app.openmultisport.core.model

/**
 * Non-generic results for the UI layers.
 *
 * [Outcome] is the expressive type and is what the core is written and tested
 * against, but a generic Kotlin sealed class crossing into Swift means casting
 * through Objective-C generics at every call site. These two plain classes
 * cross that boundary as ordinary objects with ordinary properties, so the
 * Swift and Compose code stays readable.
 */
class SnapshotResult internal constructor(
    val snapshot: CardSnapshot?,
    val failureReason: FailureReason?,
    val failureMessage: String?,
    val retryable: Boolean,
) {
    val isSuccess: Boolean get() = snapshot != null

    val requiresSignIn: Boolean get() = failureReason == FailureReason.AUTH_REQUIRED

    /** True when the failure is only a missing connection - the watch's normal state. */
    val isOffline: Boolean get() = failureReason == FailureReason.NETWORK

    companion object {
        internal fun from(outcome: Outcome<CardSnapshot>): SnapshotResult = when (outcome) {
            is Outcome.Success -> SnapshotResult(outcome.value, null, null, false)
            is Outcome.Failure -> SnapshotResult(null, outcome.reason, outcome.message, outcome.retryable)
        }
    }
}

class NotificationsResult internal constructor(
    val notifications: List<Notification>,
    val failureMessage: String?,
) {
    val isSuccess: Boolean get() = failureMessage == null

    companion object {
        internal fun from(outcome: Outcome<List<Notification>>): NotificationsResult = when (outcome) {
            is Outcome.Success -> NotificationsResult(outcome.value, null)
            is Outcome.Failure -> NotificationsResult(emptyList(), outcome.message)
        }
    }
}

class ActionResult internal constructor(
    val isSuccess: Boolean,
    val failureReason: FailureReason?,
    val failureMessage: String?,
    val retryable: Boolean,
) {
    val requiresSignIn: Boolean get() = failureReason == FailureReason.AUTH_REQUIRED

    companion object {
        internal fun from(outcome: Outcome<*>): ActionResult = when (outcome) {
            is Outcome.Success -> ActionResult(true, null, null, false)
            is Outcome.Failure -> ActionResult(false, outcome.reason, outcome.message, outcome.retryable)
        }
    }
}
