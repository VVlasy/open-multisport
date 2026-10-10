package app.openmultisport.core

import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.DeviceIdentityMode
import app.openmultisport.core.provider.demo.DemoBackend
import app.openmultisport.core.provider.demo.DemoProvider
import app.openmultisport.core.store.InMemorySecureStore
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/**
 * The custody stamp's whole life, pinned.
 *
 * Two shipped bugs live in this file as regression tests. A watch that had
 * heard a wall-clock-stamped sign-out ignored every later sync, because a
 * fresh sign-in answered custody questions with stamp zero. And recording a
 * watch contact used to rewrite the whole transfer state, so a contact racing
 * a transfer could put the old custody back.
 */
class CustodyLifecycleTest {

    private val thisDevice = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    private val clock = FixedClock(1_700_000_000_000)

    @BeforeTest fun clean() = DemoBackend.reset()
    @AfterTest fun tidy() = DemoBackend.reset()

    private val store = InMemorySecureStore()

    private fun client() = OpenMultisportClient(
        DemoProvider(clock = clock, thisInstallationId = thisDevice),
        store,
        clock,
        DeviceIdentityMode.GENERATE,
    ).also { it.adoptInstallationId(thisDevice) }

    @Test
    fun signingInStampsAFreshCustodyBaseline() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")
        val signOutMoment = clock.nowMillis()
        client.signOut()

        // The watch heard the sign-out stamped `signOutMoment`. Anything the
        // phone says about custody from here on has to beat that stamp, or the
        // wrist stays signed out for ever.
        clock.millis += 60_000
        client.signIn("demo@example.test", "x")

        assertEquals(CardLocation.PHONE, client.cardLocation)
        assertTrue(
            client.custodyChangedAtMillis > signOutMoment,
            "a sign-in must outrank the sign-out that preceded it " +
                "(baseline ${client.custodyChangedAtMillis} vs sign-out $signOutMoment)",
        )
    }

    @Test
    fun aFreshTransferClosesTheDisconnectionWindow() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")

        // The watch last spoke three days ago.
        client.recordWatchContact()
        clock.millis += 3L * 24 * 3_600_000

        client.transferToWatch("watch-1")

        // Handing the card over IS contact. The revoke exists for a watch that
        // vanished after taking the card, not for one that was quiet before.
        assertFalse(
            client.canRevokeAfterDisconnect(),
            "the 48h revoke must not be offered seconds after a transfer",
        )

        clock.millis += 49L * 3_600_000
        assertTrue(client.canRevokeAfterDisconnect(), "and must be offered once the watch has truly gone quiet")
    }

    @Test
    fun recordingAContactNeverMovesCustody() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")
        client.transferToWatch("watch-1")
        val stampAtTransfer = client.custodyChangedAtMillis
        val stateAtTransfer = store.read(app.openmultisport.core.store.StoreKeys.TRANSFER_STATE)

        clock.millis += 5_000
        client.recordWatchContact()

        assertEquals(CardLocation.WATCH, client.cardLocation, "a contact is not a custody event")
        assertEquals(stampAtTransfer, client.custodyChangedAtMillis, "and must not touch the stamp")
        // The regression that shipped: recording a contact rewrote the whole
        // transfer record, and a rewrite is a race waiting for a transfer to
        // lose. The record must be byte-identical - the stamp lives elsewhere.
        assertEquals(
            stateAtTransfer,
            store.read(app.openmultisport.core.store.StoreKeys.TRANSFER_STATE),
            "a contact must not rewrite the custody record at all",
        )
    }

    @Test
    fun aRoutineReconcileNeverRestampsCustody() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")
        // A fresh demo now opens with the card on no device; reconciling an
        // empty credential proves nothing, so register and claim first.
        client.setupRequestSms(phoneNumber = "+420777123456", privacyAccepted = true, marketingAccepted = false)
        client.setupConfirmSms(phoneNumber = "+420777123456", code = DemoBackend.SMS_CODE, installationId = thisDevice)
        client.setupAssignVirtualAccess(thisDevice)
        val snapshot = client.reloadSnapshot().snapshot!!
        client.reconcileDeviceBinding(snapshot)
        val stamp = client.custodyChangedAtMillis

        // The regression that nearly shipped: refreshing the baseline on every
        // adopted reconcile minted stamps newer than a queued transfer's
        // instruction, and a routine sync then outranked the hand-off itself.
        clock.millis += 60_000
        client.reconcileDeviceBinding(client.reloadSnapshot().snapshot!!)

        assertEquals(stamp, client.custodyChangedAtMillis, "steady-state reconciles must not touch the stamp")
    }

    @Test
    fun regainingTheRegistrationRestampsCustody() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")
        client.setupRequestSms(phoneNumber = "+420777123456", privacyAccepted = true, marketingAccepted = false)
        client.setupConfirmSms(phoneNumber = "+420777123456", code = DemoBackend.SMS_CODE, installationId = thisDevice)
        client.setupAssignVirtualAccess(thisDevice)
        client.reconcileDeviceBinding(client.reloadSnapshot().snapshot!!)

        // The card leaves and a revoke goes out, stamped with wall-clock time.
        DemoBackend.moveCardToAnotherDevice()
        client.reconcileDeviceBinding(client.reloadSnapshot().snapshot!!)
        clock.millis += 60_000
        val revokeStamp = clock.nowMillis()

        // The registration comes home - through the real flow, because the
        // demo (like the server) refuses AssignVirtualAccess for an install
        // that never confirmed an SMS.
        clock.millis += 60_000
        client.setupRequestSms(phoneNumber = "+420777123456", privacyAccepted = true, marketingAccepted = false)
        client.setupConfirmSms(phoneNumber = "+420777123456", code = DemoBackend.SMS_CODE, installationId = thisDevice)
        client.setupAssignVirtualAccess(thisDevice)
        client.reconcileDeviceBinding(client.reloadSnapshot().snapshot!!)

        assertTrue(
            client.custodyChangedAtMillis > revokeStamp,
            "a regain must outrank any revoke sent during the superseded spell",
        )
    }

    @Test
    fun theDisconnectionWindowSurvivesStatesFromBeforeTheStandaloneStamp() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")
        client.transferToWatch("watch-1")
        // An install upgraded mid-transfer: the standalone stamp does not
        // exist yet, only the field inside the transfer record.
        store.delete(app.openmultisport.core.store.StoreKeys.WATCH_CONTACT)

        clock.millis += 49L * 3_600_000

        assertTrue(
            client.canRevokeAfterDisconnect(),
            "the legacy in-record stamp must still open the window",
        )
    }
}
