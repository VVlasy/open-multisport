package app.openmultisport.core

import io.ktor.client.HttpClient
import io.ktor.client.HttpClientConfig

/** Milliseconds since the Unix epoch. */
expect fun epochMillis(): Long

/** The platform's HTTP engine: NSURLSession on Apple, OkHttp on Android/JVM. */
internal expect fun platformHttpClient(configure: HttpClientConfig<*>.() -> Unit): HttpClient

/** Indirection so tests can drive time instead of waiting for it. */
interface Clock {
    fun nowMillis(): Long
}

object SystemClock : Clock {
    override fun nowMillis(): Long = epochMillis()
}

class FixedClock(var millis: Long) : Clock {
    override fun nowMillis(): Long = millis
}
