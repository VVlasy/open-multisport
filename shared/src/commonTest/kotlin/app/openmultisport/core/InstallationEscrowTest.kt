package app.openmultisport.core

import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.DeviceBindingChange
import app.openmultisport.core.model.DeviceFingerprint
import app.openmultisport.core.model.DeviceIdentityMode
import app.openmultisport.core.model.InstallationHolder
import app.openmultisport.core.provider.demo.DemoBackend
import app.openmultisport.core.provider.demo.DemoProvider
import app.openmultisport.core.store.InMemorySecureStore
import app.openmultisport.core.store.StoreKeys
import app.openmultisport.core.sync.WatchLease
import app.openmultisport.core.sync.WatchSync
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * The installation id moving with the card.
 *
 * The id is the whole MultiSport credential, so a phone that keeps it after
 * handing the card to a watch can still mint codes - custody was policy, not
 * fact. These pin the fact: after a transfer the phone holds the fingerprint
 * and nothing that draws a code, still notices the server's registration
 * drifting, takes the id back only from the watch that has it, and loses it
 * for good with a watch it gives up on.
 */
class InstallationEscrowTest {

    private val thisDevice = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    private val clock = FixedClock(1_700_000_000_000)
    private val store = InMemorySecureStore()

    @BeforeTest fun clean() = DemoBackend.reset()
    @AfterTest fun tidy() = DemoBackend.reset()

    private fun client() = OpenMultisportClient(
        DemoProvider(clock = clock, thisInstallationId = thisDevice),
        store,
        clock,
        DeviceIdentityMode.GENERATE,
    ).also { it.adoptInstallationId(thisDevice) }

    /** Signs in and claims the card here, the way the setup wizard does. */
    private suspend fun signedInWithCard(): OpenMultisportClient {
        val client = client()
        client.signIn("demo@example.test", "x")
        client.setupRequestSms(phoneNumber = "+420777123456", privacyAccepted = true, marketingAccepted = false)
        client.setupConfirmSms(phoneNumber = "+420777123456", code = DemoBackend.SMS_CODE, installationId = thisDevice)
        client.setupAssignVirtualAccess(thisDevice)
        client.reconcileDeviceBinding(client.reloadSnapshot().snapshot!!)
        return client
    }

    private fun String.containsId(): Boolean = contains(thisDevice, ignoreCase = true)

    @Test
    fun theIdIsMintedOnceAndHeldInTheKeystore() = runTest {
        val fresh = OpenMultisportClient(DemoProvider(clock = clock), InMemorySecureStore(), clock, DeviceIdentityMode.GENERATE)
        assertNull(fresh.installationId, "nothing minted until asked")

        val minted = fresh.ensureInstallationId()

        assertNotNull(minted)
        assertEquals(minted, fresh.ensureInstallationId(), "asking again returns the same id")
        assertEquals(minted, fresh.installationId)
        assertEquals(DeviceFingerprint.of(minted), fresh.installationFingerprint)
        assertEquals(36, minted.length, "a canonical GUID")
        assertEquals(minted, minted.lowercase(), "in .NET's lowercase spelling, which the server echoes")
    }

    @Test
    fun copyModeMintsNothing() = runTest {
        val copy = OpenMultisportClient(DemoProvider(clock = clock), InMemorySecureStore(), clock)
        assertNull(copy.ensureInstallationId())
        assertNull(copy.installationId)
        assertFalse(copy.isInstallationOnWatch)
    }

    @Test
    fun aTransferMovesTheIdToTheWatchAndLeavesOnlyTheFingerprint() = runTest {
        val client = signedInWithCard()
        assertTrue(store.read(StoreKeys.SNAPSHOT)!!.containsId(), "before: the cached card carries the id")

        client.transferToWatch("watch-1")

        assertNull(client.installationId, "the phone no longer holds the id")
        assertTrue(client.isInstallationOnWatch)
        assertEquals(DeviceFingerprint.of(thisDevice), client.installationFingerprint)
        assertEquals(InstallationHolder.WATCH, client.readDeviceIdentity().holder)

        // Not in the identity record, not in the binding, not in the card.
        for (key in listOf(StoreKeys.DEVICE_IDENTITY, StoreKeys.DEVICE_BINDING, StoreKeys.SNAPSHOT)) {
            assertFalse(store.read(key)!!.containsId(), "$key must not keep the id")
        }
        val cached = client.cachedSnapshot()!!
        assertTrue(cached.credential is CheckInCredential.MultisportFingerprint)
        val rendered = client.renderCode(cached)
        assertEquals("", rendered.payload, "nothing can be drawn from a withheld credential")
        assertTrue(rendered.isStale)
    }

    @Test
    fun aRefreshWhileTheWatchHoldsTheCardKeepsTheIdOut() = runTest {
        val client = signedInWithCard()
        client.transferToWatch("watch-1")
        clock.millis += 60_000

        // The server reports the id in clear on every refresh; the phone
        // must not keep what it was just shown.
        val refreshed = client.reloadSnapshot().snapshot!!

        assertTrue(refreshed.credential is CheckInCredential.MultisportFingerprint, "the returned snapshot is withheld too")
        assertFalse(store.read(StoreKeys.SNAPSHOT)!!.containsId())
        assertEquals(DeviceBindingChange.ADOPTED, client.reconcileDeviceBinding(refreshed), "still the pair's registration")
        assertFalse(client.isDeviceSuperseded)
        assertEquals(CardLocation.WATCH, client.cardLocation)
    }

    @Test
    fun driftIsNoticedFromTheFingerprintAlone() = runTest {
        val client = signedInWithCard()
        client.transferToWatch("watch-1")

        // The member activates the card on a new phone.
        DemoBackend.moveCardToAnotherDevice()
        clock.millis += 60_000
        val moved = client.reloadSnapshot().snapshot!!

        assertEquals(DeviceBindingChange.SUPERSEDED, client.reconcileDeviceBinding(moved))
        assertTrue(client.isDeviceSuperseded)
        // While the card is out, the phone keeps no installation id at all -
        // not its own, and not the one that took over. The record names the
        // other device by its fingerprint, which is all a screen can do with
        // a GUID anyway.
        assertTrue(DeviceFingerprint.matches(client.readDeviceBinding().supersededByInstallationId, DemoBackend.OTHER_DEVICE_ID))
        assertFalse(store.read(StoreKeys.DEVICE_BINDING)!!.containsId(), "the supersede record keeps our id out too")
        assertFalse(store.read(StoreKeys.SNAPSHOT)!!.contains(DemoBackend.OTHER_DEVICE_ID), "and the other device's id out as well")
    }

    @Test
    fun theAttestationCarriesTheServersFingerprintAndWhenItWasChecked() = runTest {
        val client = signedInWithCard()
        client.transferToWatch("watch-1")
        clock.millis += 60_000
        client.reloadSnapshot()

        val attestation = client.attestation()!!

        assertEquals(DeviceFingerprint.of(thisDevice), attestation.fingerprint)
        assertEquals(clock.nowMillis(), attestation.verifiedAtMillis, "stamped with the refresh, not the send")

        // What the watch does with it: hash the id it holds and compare.
        val payload = WatchSync.encodeAttest(attestation.fingerprint, attestation.verifiedAtMillis, client.custodyChangedAtMillis)
        assertTrue(WatchSync.isAttest(payload))
        assertEquals(true, WatchSync.verifies(payload, thisDevice))
        assertEquals(false, WatchSync.verifies(payload, DemoBackend.OTHER_DEVICE_ID))
        assertNull(WatchSync.verifies(WatchSync.encodeReclaim(1L), thisDevice), "a payload without a fingerprint says nothing")
        assertFalse(payload.containsValue(thisDevice), "the id itself never rides along")
    }

    @Test
    fun aReclaimWaitsForTheIdAndTakesItBackOnAMatch() = runTest {
        val client = signedInWithCard()
        client.transferToWatch("watch-1")

        client.reclaimToPhone()

        assertEquals(CardLocation.PHONE, client.cardLocation)
        assertTrue(client.isAwaitingInstallationReturn, "custody is home, the id is not")
        assertNull(client.installationId)
        assertEquals("", client.renderCode(client.cachedSnapshot()!!).payload, "no code until the watch answers")

        // The watch answers with the id it holds.
        assertTrue(client.acceptReturnedInstallationId(thisDevice.uppercase()), "spelling is not identity")

        assertFalse(client.isAwaitingInstallationReturn)
        assertEquals(thisDevice, client.installationId)
        assertEquals(InstallationHolder.PHONE, client.readDeviceIdentity().holder)
        val cached = client.cachedSnapshot()!!
        assertTrue(cached.credential is CheckInCredential.Multisport, "the card is rebuilt without a network round trip")
        assertTrue(client.renderCode(cached).payload.isNotEmpty(), "and draws a code again")
        assertEquals(thisDevice, client.readDeviceBinding().installationId)
    }

    @Test
    fun aReturnedIdThatDoesNotMatchTheFingerprintIsRefused() = runTest {
        val client = signedInWithCard()
        client.transferToWatch("watch-1")
        client.reclaimToPhone()

        assertFalse(client.acceptReturnedInstallationId(DemoBackend.OTHER_DEVICE_ID))

        assertTrue(client.isAwaitingInstallationReturn, "still waiting for the right one")
        assertNull(client.installationId)
        assertTrue(client.cachedSnapshot()!!.credential is CheckInCredential.MultisportFingerprint)
        assertFalse(store.read(StoreKeys.DEVICE_IDENTITY)!!.contains(DemoBackend.OTHER_DEVICE_ID))
    }

    @Test
    fun aReplayedReturnOfTheSameIdIsHarmless() = runTest {
        val client = signedInWithCard()
        client.transferToWatch("watch-1")
        client.reclaimToPhone()
        assertTrue(client.acceptReturnedInstallationId(thisDevice))

        assertTrue(client.acceptReturnedInstallationId(thisDevice), "the same answer twice is still the answer")
        assertFalse(client.acceptReturnedInstallationId(DemoBackend.OTHER_DEVICE_ID), "a different id once home is somebody else's")
        assertEquals(thisDevice, client.installationId)
    }

    @Test
    fun givingUpOnTheWatchLosesTheIdAndSetupMintsAFreshOne() = runTest {
        val client = signedInWithCard()
        client.transferToWatch("watch-1")
        clock.millis += 49L * 3_600_000
        assertTrue(client.canRevokeAfterDisconnect())

        client.revokeFromWatch()

        assertEquals(CardLocation.REVOKED, client.cardLocation)
        assertNull(client.installationId)
        assertNull(client.installationFingerprint, "nothing left to verify against")
        assertFalse(client.isInstallationOnWatch)
        assertFalse(client.acceptReturnedInstallationId(thisDevice), "a watch that turns up late has nothing to return to")

        // The official app's lost-phone path: register again, with a new id.
        val fresh = client.ensureInstallationId()!!
        assertFalse(fresh.equals(thisDevice, ignoreCase = true))
        client.setupRequestSms(phoneNumber = "+420777123456", privacyAccepted = true, marketingAccepted = false)
        client.setupConfirmSms(phoneNumber = "+420777123456", code = DemoBackend.SMS_CODE, installationId = fresh)
        assertTrue(client.finishCardSetup(fresh, submitPhoto = false).isSuccess)

        assertEquals(fresh, client.installationId)
        assertEquals(CardLocation.PHONE, client.cardLocation)
        val snapshot = client.reloadSnapshot().snapshot!!
        assertEquals(DeviceBindingChange.ADOPTED, client.reconcileDeviceBinding(snapshot))
        assertTrue(client.renderCode(snapshot).payload.isNotEmpty())
    }

    @Test
    fun signingOutForgetsTheIdentity() = runTest {
        val client = signedInWithCard()
        assertNotNull(store.read(StoreKeys.DEVICE_IDENTITY))

        client.signOut()

        assertNull(store.read(StoreKeys.DEVICE_IDENTITY))
        assertNull(client.installationId)
    }

    @Test
    fun signingInMintsTheIdItRegistersWith() = runTest {
        val fresh = OpenMultisportClient(DemoProvider(clock = clock), InMemorySecureStore(), clock, DeviceIdentityMode.GENERATE)
        fresh.signIn("demo@example.test", "x")

        assertNotNull(fresh.installationId, "a sign-in in generate mode is where the id is first needed")
    }

    @Test
    fun theStoredCredentialsCarryNoId() = runTest {
        // These travel to the watch on a transfer; the id travels once, in
        // the card, and must not ride along a second time here.
        val provider = app.openmultisport.core.provider.FakeProvider(
            app.openmultisport.core.provider.ProviderCapabilities(
                offlineCode = true, visitHistory = false, usageSummary = false, sessionRefresh = false,
            ),
        )
        val client = OpenMultisportClient(provider, store, clock, DeviceIdentityMode.GENERATE)
        client.signIn("me@example.test", "secret")

        val stored = client.storedCredentialsJson()!!
        assertFalse(stored.contains(client.installationId!!))
    }

    @Test
    fun theWatchLeaseLastsFortyEightHoursFromTheLastVerification() {
        val verified = 1_700_000_000_000L
        assertFalse(WatchLease.isValid(null, verified), "never verified, never valid")
        assertTrue(WatchLease.isValid(verified, verified))
        assertTrue(WatchLease.isValid(verified, verified + WatchLease.LEASE_MILLIS - 1))
        assertFalse(WatchLease.isValid(verified, verified + WatchLease.LEASE_MILLIS))
        assertTrue(WatchLease.isValid(verified, verified - 3_600_000), "a clock set back does not expire it early")
        assertEquals(verified + WatchLease.LEASE_MILLIS, WatchLease.expiresAtMillis(verified))
        assertEquals(0L, WatchLease.remainingMillis(verified, verified + WatchLease.LEASE_MILLIS + 5))
        assertEquals(48L * 3_600_000, WatchLease.LEASE_MILLIS, "the same window after which the phone may revoke")
    }

    @Test
    fun fingerprintsAreCanonicalAndOneWay() {
        val upper = DeviceFingerprint.of(thisDevice.uppercase())
        val padded = DeviceFingerprint.of("  $thisDevice ")
        assertEquals(DeviceFingerprint.of(thisDevice), upper, "case is not identity")
        assertEquals(DeviceFingerprint.of(thisDevice), padded)
        assertEquals(64, upper.length, "hex SHA-256")
        assertFalse(upper.contains(thisDevice.take(8)))
        assertTrue(DeviceFingerprint.matches(upper, thisDevice))
        assertFalse(DeviceFingerprint.matches(upper, DemoBackend.OTHER_DEVICE_ID))
        assertFalse(DeviceFingerprint.matches(null, thisDevice))
        assertFalse(DeviceFingerprint.matches(upper, null))
    }

    @Test
    fun aWithheldCredentialRestoresOnlyFromItsOwnId() {
        val full = CheckInCredential.Multisport(cardServiceId = 4821, installationId = thisDevice, countryCode = "cz", countryWindId = 2)
        val withheld = full.withheld()

        assertEquals(full.fingerprint, withheld.fingerprint)
        assertEquals(full, withheld.restored(thisDevice.uppercase()))
        assertNull(withheld.restored(DemoBackend.OTHER_DEVICE_ID))
        assertEquals(withheld.fingerprint, CheckInCredential.fingerprintOf(withheld))
        assertEquals(full.fingerprint, CheckInCredential.fingerprintOf(full))
        assertNull(CheckInCredential.fingerprintOf(CheckInCredential.None))
    }
}
