package app.openmultisport.core

import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.model.Outcome
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.provider.FakeProvider
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.Session
import app.openmultisport.core.store.InMemorySecureStore
import app.openmultisport.core.store.StoreKeys
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

class OpenMultisportClientTest {

    private val clock = FixedClock(1_700_000_000_000)

    private fun client(
        provider: FakeProvider = FakeProvider(),
        store: InMemorySecureStore = InMemorySecureStore(),
    ) = Triple(OpenMultisportClient(provider, store, clock), provider, store)

    @Test
    fun signInPersistsTheSession() = runTest {
        val (client, _, store) = client()
        assertFalse(client.isSignedIn)

        val outcome = client.signIn("me@example.test", "secret")

        assertTrue(outcome.isSuccess)
        assertTrue(client.isSignedIn)
        assertNotNull(store.read(StoreKeys.SESSION))
    }

    @Test
    fun signInFailureIsReportedNotThrown() = runTest {
        val provider = FakeProvider().apply { failSignIn = ProviderAuthException("bad password") }
        val (client, _, _) = client(provider)

        val outcome = client.signIn("me@example.test", "wrong")

        assertEquals(FailureReason.AUTH_REQUIRED, outcome.failureOrNull?.reason)
        assertFalse(client.isSignedIn)
    }

    @Test
    fun refreshWithoutSigningInAsksForAuth() = runTest {
        val (client, _, _) = client()

        val outcome = client.refreshSnapshot()

        assertEquals(FailureReason.AUTH_REQUIRED, outcome.failureOrNull?.reason)
    }

    @Test
    fun refreshBuildsAndCachesASnapshot() = runTest {
        val (client, _, store) = client()
        client.signIn("me@example.test", "secret")

        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        assertEquals("c1", snapshot.card.id)
        assertEquals(3, snapshot.usage?.visitsUsed)
        assertEquals(1, snapshot.recentVisits.size)
        assertNotNull(store.read(StoreKeys.SNAPSHOT))
        assertEquals(snapshot, client.cachedSnapshot())
    }

    @Test
    fun historyAndUsageAreBestEffort() = runTest {
        // The app exists to show a code; losing the extras must not lose the code.
        val provider = FakeProvider().apply {
            failUsage = FakeProvider.networkFailure()
            failVisits = FakeProvider.networkFailure()
        }
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")

        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        assertNull(snapshot.usage)
        assertTrue(snapshot.recentVisits.isEmpty())
        assertEquals("code-1", client.renderCode(snapshot).payload)
    }

    @Test
    fun freshCacheIsServedWithoutCallingTheProvider() = runTest {
        val (client, provider, _) = client()
        client.signIn("me@example.test", "secret")
        client.refreshSnapshot()
        assertEquals(1, provider.cardLoads)

        clock.millis += 60_000
        val outcome = client.snapshot(maxAgeMillis = 5 * 60_000)

        assertTrue(outcome.isSuccess)
        assertEquals(1, provider.cardLoads, "a fresh cache must not hit the network")
    }

    @Test
    fun staleCacheIsStillReturnedWhenTheNetworkIsGone() = runTest {
        val (client, provider, _) = client()
        client.signIn("me@example.test", "secret")
        val original = (client.refreshSnapshot() as Outcome.Success).value

        clock.millis += 60 * 60_000
        provider.failCard = FakeProvider.networkFailure()
        val outcome = client.snapshot(maxAgeMillis = 60_000)

        assertEquals(original, outcome.successOrNull, "offline must show the last known card, not an error")
    }

    @Test
    fun authFailureOnRefreshIsNotMaskedByTheCache() = runTest {
        // Being signed out is something the user has to act on, unlike being offline.
        val (client, provider, _) = client()
        client.signIn("me@example.test", "secret")
        client.refreshSnapshot()

        clock.millis += 60 * 60_000
        provider.failCard = ProviderAuthException("token revoked")
        val outcome = client.snapshot(maxAgeMillis = 60_000)

        assertEquals(FailureReason.AUTH_REQUIRED, outcome.failureOrNull?.reason)
    }

    @Test
    fun expiredSessionIsRefreshedBeforeUse() = runTest {
        val provider = FakeProvider().apply { sessionExpiresAtMillis = clock.millis + 1_000 }
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")

        clock.millis += 10_000
        client.refreshSnapshot()

        assertEquals(1, provider.refreshes)
    }

    @Test
    fun aRotatingCredentialProducesANewCodeInTheNextStep() = runTest {
        val provider = FakeProvider().apply {
            credential = CheckInCredential.Rotating(
                symbology = Symbology.QR,
                secretBase32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                periodSeconds = 30,
                digits = 6,
            )
        }
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        val first = client.renderCode(snapshot).payload
        clock.millis += 30_000
        val second = client.renderCode(snapshot).payload

        assertTrue(first != second, "the same cached snapshot must still yield a new code over time")
        assertFalse(client.needsCodeRefresh(snapshot), "no network needed to move to the next code")
    }

    @Test
    fun signOutClearsEverything() = runTest {
        val (client, provider, store) = client()
        client.signIn("me@example.test", "secret")
        client.refreshSnapshot()

        client.signOut()

        assertFalse(client.isSignedIn)
        assertNull(store.read(StoreKeys.SNAPSHOT))
        assertEquals(1, provider.signOuts)
    }

    @Test
    fun nonGenericResultsMirrorTheOutcomes() = runTest {
        val (client, provider, _) = client()

        val notSignedIn = client.loadSnapshot()
        assertFalse(notSignedIn.isSuccess)
        assertTrue(notSignedIn.requiresSignIn)

        assertTrue(client.authenticate("me@example.test", "secret").isSuccess)
        val loaded = client.reloadSnapshot()
        assertTrue(loaded.isSuccess)
        assertEquals("c1", loaded.snapshot?.card?.id)

        clock.millis += 60 * 60_000
        provider.failCard = FakeProvider.networkFailure()
        val offline = OpenMultisportClient(FakeProvider().apply { failCard = FakeProvider.networkFailure() },
            InMemorySecureStore(), clock).loadSnapshot()
        assertTrue(offline.requiresSignIn, "no session at all still reads as sign-in required")
    }

    @Test
    fun cancellationIsNotSwallowedAsAFailure() = runTest {
        // A cancelled scope must actually cancel: catching Throwable around the
        // provider calls would otherwise turn it into an ordinary failure and
        // the coroutine would carry on.
        val provider = object : FakeProvider() {
            override suspend fun loadCard(session: Session): Card =
                throw CancellationException("scope cancelled")
        }
        val client = OpenMultisportClient(provider, InMemorySecureStore(), clock)
        client.signIn("me@example.test", "secret")

        assertFailsWith<CancellationException> { client.refreshSnapshot() }
    }
}
