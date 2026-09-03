package app.openmultisport.core.model

/**
 * A check-in a reader refused, as the server reports it while the code is on
 * screen - the official app's `FailedVisitErrorResponse`.
 *
 * [title] and [content] are the operator's own words, already in the app's
 * language and meant to be shown as they are. [registrationStatus] is the
 * code behind them; the official app only logs it.
 */
data class FailedVisit(
    val title: String,
    val content: String,
    val registrationStatus: String? = null,
)
