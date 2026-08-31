package app.openmultisport.core.model

/**
 * Result type for every public call.
 *
 * Kotlin exceptions crossing into Swift are only catchable when a function is
 * annotated `@Throws`, and an uncaught one terminates the app. Returning a
 * value instead keeps the Swift and Kotlin sides honest about failure.
 */
sealed class Outcome<out T> {
    data class Success<T>(val value: T) : Outcome<T>()

    data class Failure(
        val reason: FailureReason,
        val message: String,
        val retryable: Boolean = reason.retryableByDefault,
    ) : Outcome<Nothing>()

    val successOrNull: T? get() = (this as? Success)?.value
    val failureOrNull: Failure? get() = this as? Failure
    val isSuccess: Boolean get() = this is Success
}

enum class FailureReason(val retryableByDefault: Boolean) {
    /** No usable connection - on the watch this is normal, not an error. */
    NETWORK(true),

    /** Signed out, or the token no longer works. */
    AUTH_REQUIRED(false),

    RATE_LIMITED(true),

    /** The provider does not implement this, e.g. no visit history. */
    NOT_SUPPORTED(false),

    SERVER(true),

    /** An endpoint answered in a shape the client did not expect - re-sniff. */
    PROTOCOL(false),

    UNKNOWN(false),
}
