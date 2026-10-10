package app.openmultisport.core

import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceBindingChange
import app.openmultisport.core.model.DeviceIdentityMode
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.model.Outcome
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.provider.FakeProvider
import app.openmultisport.core.provider.ProviderAuthException
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.SnapshotCodec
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

    // ── device binding ─────────────────────────────────────────────────────
    // The phone and the watch share one virtual-access registration, so a card
    // activated elsewhere retires both of them at once.

    private fun multisportProvider(installationId: String) = FakeProvider().apply {
        credential = CheckInCredential.Multisport(
            symbology = Symbology.QR,
            cardServiceId = 4242,
            installationId = installationId,
            countryCode = "cz",
            countryWindId = 2,
        )
    }

    @Test
    fun theFirstSnapshotAdoptsWhateverDeviceTheServerReports() = runTest {
        val (client, _, _) = client(multisportProvider("11111111-1111-1111-1111-111111111111"))
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        assertEquals(DeviceBindingChange.ADOPTED, client.reconcileDeviceBinding(snapshot))
        assertFalse(client.isDeviceSuperseded)
        assertEquals("11111111-1111-1111-1111-111111111111", client.readDeviceBinding().installationId)
    }

    @Test
    fun theSameDeviceOnEveryRefreshChangesNothing() = runTest {
        val (client, _, _) = client(multisportProvider("11111111-1111-1111-1111-111111111111"))
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value
        client.reconcileDeviceBinding(snapshot)

        assertEquals(DeviceBindingChange.UNCHANGED, client.reconcileDeviceBinding(snapshot))
        assertFalse(client.isDeviceSuperseded)
    }

    @Test
    fun activatingOnAnotherDeviceSupersedesThisOne() = runTest {
        val provider = multisportProvider("11111111-1111-1111-1111-111111111111")
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")
        client.reconcileDeviceBinding((client.refreshSnapshot() as Outcome.Success).value)

        // The member activates the card on a new phone; the server starts
        // handing out its installation id instead.
        provider.credential = (provider.credential as CheckInCredential.Multisport)
            .copy(installationId = "22222222-2222-2222-2222-222222222222")
        clock.millis += 60_000
        val moved = (client.refreshSnapshot() as Outcome.Success).value

        assertEquals(DeviceBindingChange.SUPERSEDED, client.reconcileDeviceBinding(moved))
        assertTrue(client.isDeviceSuperseded)
        assertEquals(
            "22222222-2222-2222-2222-222222222222",
            client.readDeviceBinding().supersededByInstallationId,
        )
    }

    @Test
    fun aSupersededDeviceStaysSupersededAcrossRefreshes() = runTest {
        val provider = multisportProvider("11111111-1111-1111-1111-111111111111")
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")
        client.reconcileDeviceBinding((client.refreshSnapshot() as Outcome.Success).value)
        provider.credential = (provider.credential as CheckInCredential.Multisport)
            .copy(installationId = "22222222-2222-2222-2222-222222222222")
        clock.millis += 60_000
        client.reconcileDeviceBinding((client.refreshSnapshot() as Outcome.Success).value)

        clock.millis += 60_000
        val again = (client.refreshSnapshot() as Outcome.Success).value

        assertEquals(DeviceBindingChange.SUPERSEDED, client.reconcileDeviceBinding(again))
    }

    @Test
    fun reactivatingHereLiftsTheSupersede() = runTest {
        val provider = multisportProvider("11111111-1111-1111-1111-111111111111")
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")
        client.reconcileDeviceBinding((client.refreshSnapshot() as Outcome.Success).value)
        provider.credential = (provider.credential as CheckInCredential.Multisport)
            .copy(installationId = "22222222-2222-2222-2222-222222222222")
        clock.millis += 60_000
        client.reconcileDeviceBinding((client.refreshSnapshot() as Outcome.Success).value)
        assertTrue(client.isDeviceSuperseded)

        // The member activates this device again; the registration comes back.
        provider.credential = (provider.credential as CheckInCredential.Multisport)
            .copy(installationId = "11111111-1111-1111-1111-111111111111")
        clock.millis += 60_000
        val back = (client.refreshSnapshot() as Outcome.Success).value

        assertEquals(DeviceBindingChange.ADOPTED, client.reconcileDeviceBinding(back))
        assertFalse(client.isDeviceSuperseded)
    }

    @Test
    fun aCredentialWithNoDeviceBindingIsNeverSuperseded() = runTest {
        // A static or TOTP card is not tied to a registered device at all.
        val (client, _, _) = client()
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        assertEquals(DeviceBindingChange.UNCHANGED, client.reconcileDeviceBinding(snapshot))
        assertFalse(client.isDeviceSuperseded)
    }

    // ---------------------------------------------------------- generate mode
    // A client told its own installation id impersonates nothing: the card is
    // live only once the server registration actually points at this device.

    private val ours = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"

    private fun generateModeClient(provider: FakeProvider, store: InMemorySecureStore = InMemorySecureStore()) =
        OpenMultisportClient(provider, store, clock, identityMode = DeviceIdentityMode.GENERATE)
            .also { it.adoptInstallationId(ours) }

    @Test
    fun generateModeWithTheCardOnAnotherDeviceIsSuperseded() = runTest {
        val client = generateModeClient(multisportProvider("11111111-1111-1111-1111-111111111111"))
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        assertEquals(DeviceBindingChange.SUPERSEDED, client.reconcileDeviceBinding(snapshot))
        assertTrue(client.isDeviceSuperseded)
        assertEquals(
            "11111111-1111-1111-1111-111111111111",
            client.readDeviceBinding().supersededByInstallationId,
        )
    }

    @Test
    fun generateModeAdoptsOnlyOnceTheServerNamesThisDevice() = runTest {
        val provider = multisportProvider("11111111-1111-1111-1111-111111111111")
        val client = generateModeClient(provider)
        client.signIn("me@example.test", "secret")
        client.reconcileDeviceBinding((client.refreshSnapshot() as Outcome.Success).value)
        assertTrue(client.isDeviceSuperseded)

        // Card setup ran: AssignVirtualAccess moved the registration here.
        provider.credential = (provider.credential as CheckInCredential.Multisport)
            .copy(installationId = ours)
        clock.millis += 60_000
        val mine = (client.refreshSnapshot() as Outcome.Success).value

        assertEquals(DeviceBindingChange.ADOPTED, client.reconcileDeviceBinding(mine))
        assertFalse(client.isDeviceSuperseded)
        assertEquals(ours, client.readDeviceBinding().installationId)
    }

    @Test
    fun generateModeNeverAdoptsAForeignIdEvenOnFirstSight() = runTest {
        // The copy-mode client would adopt this and show the other device's QR.
        val provider = multisportProvider("11111111-1111-1111-1111-111111111111")
        val (copyMode, _, _) = client(provider)
        copyMode.signIn("me@example.test", "secret")
        assertEquals(
            DeviceBindingChange.ADOPTED,
            copyMode.reconcileDeviceBinding((copyMode.refreshSnapshot() as Outcome.Success).value),
        )

        val generateMode = generateModeClient(multisportProvider("11111111-1111-1111-1111-111111111111"))
        generateMode.signIn("me@example.test", "secret")
        val snapshot = (generateMode.refreshSnapshot() as Outcome.Success).value

        assertEquals(DeviceBindingChange.SUPERSEDED, generateMode.reconcileDeviceBinding(snapshot))
        assertEquals(ours, generateMode.readDeviceBinding().installationId)
    }

    @Test
    fun aCardWithNoVirtualAccessNeedsSetup() = runTest {
        val provider = FakeProvider().apply { credential = CheckInCredential.None }
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        assertTrue(client.cardNeedsSetup(snapshot))
        // Nothing to be superseded by - it was never registered anywhere.
        assertEquals(DeviceBindingChange.UNCHANGED, client.reconcileDeviceBinding(snapshot))
        assertFalse(client.isDeviceSuperseded)
    }

    @Test
    fun anUnregisteredCardInGenerateModeAlsoWaitsForSetup() = runTest {
        val provider = FakeProvider().apply { credential = CheckInCredential.None }
        val client = generateModeClient(provider)
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        assertTrue(client.cardNeedsSetup(snapshot))
        // UNCHANGED, not SUPERSEDED: registered nowhere means no other device
        // holds the card, so nothing here was retired - and the distinction is
        // what the watch hears ("not set up yet" vs "card is on another
        // device"). SUPERSEDED here once sent every fresh sign-in's watch a
        // false "card is on another device".
        assertEquals(DeviceBindingChange.UNCHANGED, client.reconcileDeviceBinding(snapshot))
    }

    @Test
    fun anAbsentCredentialRendersNoCodeRatherThanThrowing() = runTest {
        val provider = FakeProvider().apply { credential = CheckInCredential.None }
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        val code = client.renderCode(snapshot)
        assertEquals("", code.payload)
        assertTrue(code.isStale)
    }

    @Test
    fun submittingAPhotoFlipsTheCardToUnverifiedBeforeTheServerSaysSo() = runTest {
        val (client, _, _) = client()
        client.signIn("me@example.test", "secret")
        val snapshot = (client.refreshSnapshot() as Outcome.Success).value

        val pending = client.markPhotoPending(snapshot)

        assertEquals(PhotoVerificationStatus.UNVERIFIED, pending.photoVerificationStatus)
        // Cached, so a relaunch offline still shows the banner.
        assertEquals(PhotoVerificationStatus.UNVERIFIED, client.cachedSnapshot()?.photoVerificationStatus)
    }

    @Test
    fun aBindingWrittenInGenerateModeIsUselessToCopyModeUntilItIsCleared() = runTest {
        // Regression: the binding's installationId means "this install" in
        // generate mode and "the registered device" in copy mode, so carrying
        // one across a mode switch leaves a card that can never match again.
        // The UI clears it on the switch; this pins down why it must.
        val store = InMemorySecureStore()
        val provider = multisportProvider("11111111-1111-1111-1111-111111111111")
        val generateMode = generateModeClient(provider, store)
        generateMode.signIn("me@example.test", "secret")
        generateMode.reconcileDeviceBinding((generateMode.refreshSnapshot() as Outcome.Success).value)
        assertTrue(generateMode.isDeviceSuperseded)

        // Same store, copy mode now. The stale binding claims our own id, which
        // the server will never report, so the supersede can never lift.
        val copyMode = OpenMultisportClient(provider, store, clock)
        val snapshot = (copyMode.refreshSnapshot() as Outcome.Success).value
        assertEquals(DeviceBindingChange.SUPERSEDED, copyMode.reconcileDeviceBinding(snapshot))

        copyMode.clearDeviceBinding()

        assertEquals(DeviceBindingChange.ADOPTED, copyMode.reconcileDeviceBinding(snapshot))
        assertFalse(copyMode.isDeviceSuperseded)
    }

    @Test
    fun signingOutForgetsTheBinding() = runTest {
        val (client, _, store) = client(multisportProvider("11111111-1111-1111-1111-111111111111"))
        client.signIn("me@example.test", "secret")
        client.reconcileDeviceBinding((client.refreshSnapshot() as Outcome.Success).value)
        assertNotNull(store.read(StoreKeys.DEVICE_BINDING))

        client.signOut()

        assertNull(store.read(StoreKeys.DEVICE_BINDING))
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

    // ------------------------------------------------------ failed visits

    @Test
    fun aRefusedVisitIsPassedThroughAndNothingIsAskedWhenSignedOut() = runTest {
        val provider = FakeProvider().apply {
            failedVisit = FailedVisit("Entry refused", "Already used here today", "2")
        }
        val (client, _, _) = client(provider)

        // Signed out: quiet, and the provider is never bothered.
        assertNull(client.fetchFailedVisit())
        assertEquals(0, provider.failedVisitChecks)

        client.signIn("me@example.test", "secret")
        assertEquals("Entry refused", client.fetchFailedVisit()?.title)

        provider.failedVisit = null
        assertNull(client.fetchFailedVisit())
        assertEquals(2, provider.failedVisitChecks)
    }

    @Test
    fun aProviderFailureWhilePollingIsNullNotAThrow() = runTest {
        val provider = object : FakeProvider() {
            override suspend fun checkFailedVisit(session: Session): FailedVisit? = throw FakeProvider.networkFailure()
        }
        val (client, _, _) = client(provider)
        client.signIn("me@example.test", "secret")

        assertNull(client.fetchFailedVisit())
        assertEquals(FailureReason.NETWORK, client.checkFailedVisit().failureOrNull?.reason)
    }

    // ------------------------------------------------ photo status override

    @Test
    fun thePhotoStatusOverrideIsALensOverTheStoredSnapshot() = runTest {
        val provider = FakeProvider().apply { photoStatus = PhotoVerificationStatus.VERIFIED }
        val (client, _, store) = client(provider)
        client.signIn("me@example.test", "secret")
        client.refreshSnapshot()
        assertEquals(PhotoVerificationStatus.VERIFIED, client.cachedSnapshot()?.photoVerificationStatus)
        assertNull(client.photoStatusOverride)

        val overridden = client.setPhotoStatusOverride(PhotoVerificationStatus.REJECTED)

        assertEquals(PhotoVerificationStatus.REJECTED, overridden?.photoVerificationStatus)
        assertEquals(PhotoVerificationStatus.REJECTED, client.cachedSnapshot()?.photoVerificationStatus)
        assertEquals("REJECTED", client.photoStatusOverrideName)
        // A refresh under the override still reads the override...
        val refreshed = (client.refreshSnapshot() as Outcome.Success).value
        assertEquals(PhotoVerificationStatus.REJECTED, refreshed.photoVerificationStatus)
        // ...but stores the server's answer, untouched.
        val stored = SnapshotCodec.decode(store.read(StoreKeys.SNAPSHOT)!!)!!
        assertEquals(PhotoVerificationStatus.VERIFIED, stored.photoVerificationStatus)
        // Lifting it shows the real status at once, with no network involved.
        provider.failCard = FakeProvider.networkFailure()
        assertEquals(PhotoVerificationStatus.VERIFIED, client.setPhotoStatusOverride(null)?.photoVerificationStatus)
        assertNull(client.photoStatusOverride)
    }

    @Test
    fun theOverrideByNameAcceptsEnumNamesAndLiftsOnAnythingElse() = runTest {
        val (client, _, _) = client()
        client.signIn("me@example.test", "secret")
        client.refreshSnapshot()

        assertEquals(PhotoVerificationStatus.UNVERIFIED, client.setPhotoStatusOverrideNamed("UNVERIFIED")?.photoVerificationStatus)
        assertEquals(PhotoVerificationStatus.UNVERIFIED, client.photoStatusOverride)
        client.setPhotoStatusOverrideNamed("not a status")
        assertNull(client.photoStatusOverride)
        client.setPhotoStatusOverrideNamed("REJECTED")
        client.setPhotoStatusOverrideNamed(null)
        assertNull(client.photoStatusOverride)
    }

    @Test
    fun markingThePhotoPendingUnderAnOverrideKeepsTheStoredStatusHonest() = runTest {
        val provider = FakeProvider().apply { photoStatus = PhotoVerificationStatus.VERIFIED }
        val (client, _, store) = client(provider)
        client.signIn("me@example.test", "secret")
        client.refreshSnapshot()
        client.setPhotoStatusOverride(PhotoVerificationStatus.VERIFIED)
        provider.photoStatus = PhotoVerificationStatus.UNVERIFIED

        val shown = client.markPhotoPending(client.cachedSnapshot()!!)

        // The override still wins on screen, and the store says what really happened.
        assertEquals(PhotoVerificationStatus.VERIFIED, shown.photoVerificationStatus)
        val stored = SnapshotCodec.decode(store.read(StoreKeys.SNAPSHOT)!!)!!
        assertEquals(PhotoVerificationStatus.UNVERIFIED, stored.photoVerificationStatus)
        // The stored status is the one judged unresolved, so a visit can still resolve it.
        provider.photoStatus = PhotoVerificationStatus.VERIFIED
        assertNotNull(client.refreshPhotoStatusIfUnresolved())
        assertEquals(PhotoVerificationStatus.VERIFIED, SnapshotCodec.decode(store.read(StoreKeys.SNAPSHOT)!!)?.photoVerificationStatus)
    }

    @Test
    fun theOverrideSurvivesSignOutLikeASetting() = runTest {
        val (client, _, _) = client()
        client.signIn("me@example.test", "secret")
        client.setPhotoStatusOverride(PhotoVerificationStatus.REJECTED)

        client.signOut()

        assertEquals(PhotoVerificationStatus.REJECTED, client.photoStatusOverride)
        assertNull(client.cachedSnapshot())
    }
}
