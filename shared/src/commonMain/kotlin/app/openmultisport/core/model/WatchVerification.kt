package app.openmultisport.core.model

/**
 * The one request a watch with no client of its own can make to learn which
 * installation id the server currently reports, so it can renew its own
 * lease without the phone app's help.
 *
 * A Garmin runs Monkey C, not this core, but it can issue an HTTP request
 * through Garmin Connect Mobile on the phone. Rather than teach the watch the
 * API, the provider that knows the API writes the request down - the URL,
 * the headers including the bearer token, and the name of the field in the
 * JSON answer that holds the id - and the phone hands it to the watch with
 * the card. The watch performs it and compares; everything about the API
 * stays here. A 401 from the server is the watch's cue to ask the phone for
 * a fresh one, which the phone writes after signing in again.
 */
data class WatchVerificationRequest(
    val url: String,
    val headers: Map<String, String>,
    /** The top-level field of the JSON answer that carries the registered installation id. */
    val installationIdField: String,
)

/**
 * The sign-in a watch with no client of its own can make itself, written
 * down by the provider that knows the API: a form POST with these fields,
 * and the field of the JSON answer that carries the bearer token. With it
 * the watch renews its own [WatchVerificationRequest] when the token the
 * phone wrote expires, without the phone - at the price of the member's
 * credentials living on the watch, in its plain storage. That is the
 * member's call, and the app says so.
 */
data class WatchSignInRequest(
    val url: String,
    val headers: Map<String, String>,
    /** The form fields, sent as `application/x-www-form-urlencoded`. */
    val form: Map<String, String>,
    /** The top-level field of the JSON answer that carries the bearer token. */
    val tokenField: String,
    /** The top-level field with the token's lifetime in seconds, or null when the answer has none. */
    val expiresField: String?,
)
