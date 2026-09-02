package app.openmultisport.core

import app.openmultisport.core.provider.FakeProvider
import app.openmultisport.core.store.InMemorySecureStore
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals

/**
 * The consent upsert has exactly two shapes the official app sends - both
 * booleans, or neither - and a capture showed the server answering the third
 * shape, `(null, true)`, with a 500. The client's API is built so that shape
 * cannot be expressed; these pin what each entry point puts on the wire.
 */
class NotificationConsentShapeTest {

    private val provider = FakeProvider()
    private val client = OpenMultisportClient(provider, InMemorySecureStore(), FixedClock(1))

    @Test
    fun registeringTheDeviceTouchesNeitherConsent() = runTest {
        client.signIn("me@example.test", "secret")

        client.registerNotificationDevice()

        assertEquals(null to null, provider.lastConsents)
    }

    @Test
    fun recordingADecisionSendsBothConsentsTogether() = runTest {
        client.signIn("me@example.test", "secret")

        client.setNotificationConsents(marketing = false, system = true)

        assertEquals<Pair<Boolean?, Boolean?>>(false to true, provider.lastConsents!!)
    }

    @Test
    fun neitherCallReachesTheProviderWithoutASession() = runTest {
        client.registerNotificationDevice()
        client.setNotificationConsents(marketing = true, system = true)

        assertEquals(null, provider.lastConsents)
    }
}
