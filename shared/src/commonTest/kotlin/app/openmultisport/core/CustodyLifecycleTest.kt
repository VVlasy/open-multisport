package app.openmultisport.core

import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.provider.demo.DemoBackend
import app.openmultisport.core.provider.demo.DemoProvider
import app.openmultisport.core.store.InMemorySecureStore
import app.openmultisport.core.store.StoreKeys
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * The custody stamp's whole life, pinned.
 *
 * The card never leaves the phone; the stamp is what the phone puts on what it
 * tells its watches. A watch that had heard a wall-clock-stamped sign-out
 * ignored every later sync, because a fresh sign-in answered with stamp zero:
 * that shipped once and lives here as a regression test. So does the 1.2
 * upgrade, where a card handed to one watch has to come back to the phone.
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
        thisDevice,
    )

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

        assertEquals(CardLocation.PHONE, client.readTransferState().location)
        assertTrue(
            client.custodyChangedAtMillis > signOutMoment,
            "a sign-in must outrank the sign-out that preceded it " +
                "(baseline ${client.custodyChangedAtMillis} vs sign-out $signOutMoment)",
        )
    }

    @Test
    fun aCardHandedToAWatchIn12ComesBackToThePhone() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")
        // What 1.2 wrote after a transfer, extra fields and all.
        store.write(
            StoreKeys.TRANSFER_STATE,
            """{"location":"WATCH","transferredAtMillis":1,"lastWatchContactMillis":1,""" +
                """"watchDeviceId":"watch-1","custodyChangedAtMillis":5}""",
        )
        clock.millis += 60_000

        assertEquals(CardLocation.PHONE, client.readTransferState().location)
        // Newer than the transfer the watch applied, or the watch would ignore
        // the phone and go on believing it holds the card alone.
        assertEquals(clock.nowMillis(), client.custodyChangedAtMillis)
        // Migrated once, not on every read: a stamp that moved on every sync
        // would be news every time.
        clock.millis += 60_000
        assertEquals(clock.nowMillis() - 60_000, client.custodyChangedAtMillis)
    }

    @Test
    fun aWatchCutOffIn12ComesBackToo() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")
        store.write(StoreKeys.TRANSFER_STATE, """{"location":"REVOKED","custodyChangedAtMillis":5}""")

        assertEquals(CardLocation.PHONE, client.readTransferState().location)
        assertTrue(client.custodyChangedAtMillis > 5)
    }

    @Test
    fun recordingAContactNeverTouchesCustody() = runTest {
        val client = client()
        client.signIn("demo@example.test", "x")
        val stamp = client.custodyChangedAtMillis
        val record = store.read(StoreKeys.TRANSFER_STATE)

        clock.millis += 5_000
        client.recordWatchContact()

        assertEquals(stamp, client.custodyChangedAtMillis, "a contact is not a custody event")
        assertEquals(record, store.read(StoreKeys.TRANSFER_STATE))
        assertEquals(clock.nowMillis(), client.watchLastContactMillis)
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

        // A stamp that moved on every adopted reconcile would make every
        // routine sync look like news to the watch.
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
}
