package app.openmultisport.core.provider.demo

import app.openmultisport.core.OpenMultisportClient
import app.openmultisport.core.FixedClock
import app.openmultisport.core.model.AssignAccessResult
import app.openmultisport.core.model.CardSetupOutcome
import app.openmultisport.core.model.CardLocation
import app.openmultisport.core.model.DeviceIdentityMode
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.SmsCodeResult
import app.openmultisport.core.model.SmsConfirmResult
import app.openmultisport.core.provider.SignInRequest
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import app.openmultisport.core.store.InMemorySecureStore
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * The demo backend is only worth having if it behaves like the real one in the
 * ways these flows turn on - so it gets the same tests the real path would.
 */
class DemoBackendTest {

    private val thisDevice = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"

    // A singleton standing in for a server: reset around every test so the
    // order they run in cannot matter.
    @BeforeTest fun clean() = DemoBackend.reset()
    @AfterTest fun tidy() = DemoBackend.reset()

    private fun provider() = DemoProvider(thisInstallationId = thisDevice)

    private suspend fun session() = provider().signIn(SignInRequest("demo@example.test", "x"))

    @Test
    fun aFreshDemoAccountOpensWithTheCardOnNoDevice() = runTest {
        val provider = provider()
        val session = provider.signIn(SignInRequest("demo@example.test", "x"))

        val credential = provider.loadCredential(session)

        // Like a real account on a new phone: nothing set up anywhere, so the
        // app opens on "set up virtual card on this device" - the flow itself
        // is the demo's front door.
        assertIs<CheckInCredential.None>(credential)
    }

    @Test
    fun movingTheCardElsewhereChangesTheRegisteredDevice() = runTest {
        val provider = provider()
        val session = provider.signIn(SignInRequest("demo@example.test", "x"))
        provider.loadCredential(session)

        DemoBackend.moveCardToAnotherDevice()

        val credential = provider.loadCredential(session)
        assertIs<CheckInCredential.Multisport>(credential)
        assertEquals(DemoBackend.OTHER_DEVICE_ID, credential.installationId)
        assertEquals(false, provider.checkMatchingDevice(session).isMatching)
    }

    @Test
    fun aCardOnNoDeviceHasNoCredentialAndNoPhotoStatus() = runTest {
        val provider = provider()
        val session = provider.signIn(SignInRequest("demo@example.test", "x"))
        provider.loadCredential(session)

        DemoBackend.clearVirtualAccess()

        assertEquals(CheckInCredential.None, provider.loadCredential(session))
        assertNull(provider.loadPhotoVerificationStatus(session))
        assertEquals(false, provider.checkMatchingDevice(session).hasActiveRegistrations)
    }

    @Test
    fun theCardCannotBeClaimedWithoutConfirmingAnSmsCodeFirst() = runTest {
        DemoBackend.moveCardToAnotherDevice()

        assertEquals(
            AssignAccessResult.INSTALLATION_NOT_ACTIVE,
            DemoBackend.assignVirtualAccess(thisDevice),
        )
        assertEquals(DemoBackend.OTHER_DEVICE_ID, DemoBackend.virtualAccessInstallationId)
    }

    @Test
    fun theWholeSetupFlowMovesTheCardHere() = runTest {
        val provider = provider()
        val session = session()
        DemoBackend.moveCardToAnotherDevice()

        assertEquals(SmsCodeResult.OK, provider.requestSmsCode(session, "+420123456789", true, false, DEVICE))
        assertEquals(
            SmsConfirmResult.OK,
            provider.confirmSmsCode(session, "+420123456789", DemoBackend.SMS_CODE, thisDevice, DEVICE),
        )
        assertEquals(AssignAccessResult.OK, provider.assignVirtualAccess(session, thisDevice))

        val credential = provider.loadCredential(session)
        assertIs<CheckInCredential.Multisport>(credential)
        assertEquals(thisDevice, credential.installationId)
        assertTrue(provider.checkMatchingDevice(session).isMatching)
    }

    @Test
    fun theWrongSmsCodeIsRejectedAndClaimsNothing() = runTest {
        val provider = provider()
        val session = session()
        DemoBackend.moveCardToAnotherDevice()
        provider.requestSmsCode(session, "+420123456789", true, false, DEVICE)

        assertEquals(
            SmsConfirmResult.INVALID_CODE,
            provider.confirmSmsCode(session, "+420123456789", DemoBackend.SMS_CODE + 1, thisDevice, DEVICE),
        )
        assertEquals(DemoBackend.OTHER_DEVICE_ID, DemoBackend.virtualAccessInstallationId)
    }

    @Test
    fun aPhotoChangePutsTheCardBackInReviewUntilItIsApproved() = runTest {
        val provider = provider()
        val session = session()
        // Photo status only exists once the card is set up somewhere; a fresh
        // account now opens unset, so claim it here first.
        DemoBackend.requestSms("+420777123456")
        DemoBackend.confirmSms(DemoBackend.SMS_CODE, thisDevice)
        DemoBackend.assignVirtualAccess(thisDevice)
        provider.loadCredential(session)
        assertEquals(PhotoVerificationStatus.VERIFIED, provider.loadPhotoVerificationStatus(session))

        provider.submitPhotoChange(session)
        assertEquals(PhotoVerificationStatus.UNVERIFIED, provider.loadPhotoVerificationStatus(session))

        DemoBackend.approvePhoto()
        assertEquals(PhotoVerificationStatus.VERIFIED, provider.loadPhotoVerificationStatus(session))

        DemoBackend.rejectPhoto()
        assertEquals(PhotoVerificationStatus.REJECTED, provider.loadPhotoVerificationStatus(session))
    }

    // ── The photo step of setup ───────────────────────────────────────

    @Test
    fun finishingSetupWithAPhotoSubmitsItThenMovesTheCard() = runTest {
        val client = generateModeClient()
        client.signIn("demo@example.test", "x")
        DemoBackend.moveCardToAnotherDevice()
        registerThisDevice(client)

        val outcome = client.finishCardSetup(thisDevice, submitPhoto = true)

        assertTrue(outcome.isSuccess)
        assertEquals("OK", outcome.photoStatus)
        assertEquals(thisDevice, DemoBackend.virtualAccessInstallationId)
        // A submitted photo goes back into review, as the real one does.
        assertEquals(PhotoVerificationStatus.UNVERIFIED, DemoBackend.photoStatus)
    }

    @Test
    fun finishingSetupWithoutAPhotoMovesTheCardAndLeavesThePhotoAlone() = runTest {
        val client = generateModeClient()
        client.signIn("demo@example.test", "x")
        DemoBackend.moveCardToAnotherDevice()
        registerThisDevice(client)

        val outcome = client.finishCardSetup(thisDevice, submitPhoto = false)

        assertTrue(outcome.isSuccess)
        assertNull(outcome.photoStatus)
        assertEquals(thisDevice, DemoBackend.virtualAccessInstallationId)
        assertEquals(PhotoVerificationStatus.VERIFIED, DemoBackend.photoStatus)
    }

    @Test
    fun aPhotoTheServerRefusesStopsTheCardMoving() = runTest {
        // The official app reaches AssignVirtualAccess only after a successful
        // SubmitPhotoChange, so a refused photo must leave the card where it is.
        val client = generateModeClient()
        client.signIn("demo@example.test", "x")
        DemoBackend.moveCardToAnotherDevice()
        registerThisDevice(client)
        DemoBackend.refusePhotoChange = true

        val outcome = client.finishCardSetup(thisDevice, submitPhoto = true)

        assertFalse(outcome.isSuccess)
        assertTrue(outcome.blockedByPhoto)
        assertEquals(CardSetupOutcome.NOT_ATTEMPTED, outcome.assignStatus)
        assertEquals("LIMIT_EXCEEDED", outcome.photoStatus)
        assertEquals(DemoBackend.OTHER_DEVICE_ID, DemoBackend.virtualAccessInstallationId)
    }

    @Test
    fun aRefusedPhotoStillLeavesTheCardClaimableWithoutOne() = runTest {
        val client = generateModeClient()
        client.signIn("demo@example.test", "x")
        DemoBackend.moveCardToAnotherDevice()
        registerThisDevice(client)
        DemoBackend.refusePhotoChange = true
        assertFalse(client.finishCardSetup(thisDevice, submitPhoto = true).isSuccess)

        val retry = client.finishCardSetup(thisDevice, submitPhoto = false)

        assertTrue(retry.isSuccess)
        assertEquals(thisDevice, DemoBackend.virtualAccessInstallationId)
    }

    // ── The bug: setup finishes, the app still says "another device" ──

    @Test
    fun claimingTheCardHereClearsTheSupersededState() = runTest {
        val client = generateModeClient()
        client.signIn("demo@example.test", "x")
        DemoBackend.moveCardToAnotherDevice()

        // Seeing the card on another device is what marks this one superseded.
        val before = client.reloadSnapshot().snapshot!!
        client.reconcileDeviceBinding(before)
        assertTrue(client.isDeviceSuperseded, "expected the card to read as elsewhere first")

        registerThisDevice(client)
        assertTrue(client.finishCardSetup(thisDevice, submitPhoto = true).isSuccess)

        // What the app does next: reload and settle the binding against it.
        val after = client.reloadSnapshot().snapshot!!
        client.reconcileDeviceBinding(after)

        assertEquals(thisDevice, DemoBackend.virtualAccessInstallationId)
        assertFalse(client.isDeviceSuperseded, "the card is on this device now")
    }

    @Test
    fun claimingTheCardHereEndsAnyCustodyItHadElsewhere() = runTest {
        val client = generateModeClient()
        client.signIn("demo@example.test", "x")
        // A watch that went away and was cut off: custody says REVOKED.
        client.revokeFromWatch()
        assertEquals(CardLocation.REVOKED, client.cardLocation)

        DemoBackend.moveCardToAnotherDevice()
        registerThisDevice(client)
        assertTrue(client.finishCardSetup(thisDevice, submitPhoto = true).isSuccess)

        // Settings used to go on offering "use the card on this iPhone again"
        // for a card that had just been claimed on this iPhone.
        assertEquals(CardLocation.PHONE, client.cardLocation)
    }

    @Test
    fun signingOutForgetsWhereTheCardWas() = runTest {
        val client = generateModeClient()
        client.signIn("demo@example.test", "x")
        client.revokeFromWatch()

        client.signOut()

        // Nothing is signed in, so nothing holds the card - and the next
        // sign-in must not inherit a story about someone else's watch.
        assertEquals(CardLocation.PHONE, client.cardLocation)
    }

    private fun generateModeClient() =
        OpenMultisportClient(provider(), InMemorySecureStore(), FixedClock(1), DeviceIdentityMode.GENERATE)
            .also { it.adoptInstallationId(thisDevice) }

    /** Walks the SMS half of setup so the card is claimable by this device. */
    private suspend fun registerThisDevice(client: OpenMultisportClient) {
        client.setupRequestSms("+420123456789", true, false)
        client.setupConfirmSms("+420123456789", DemoBackend.SMS_CODE, thisDevice)
    }

    @Test
    fun theSeedRunsOnceSoDeveloperControlsAreNotUndoneByTheNextRefresh() = runTest {
        val provider = provider()
        val session = session()
        provider.loadCredential(session)

        DemoBackend.clearVirtualAccess()
        provider.loadCredential(session)
        provider.loadCredential(session)

        assertNull(DemoBackend.virtualAccessInstallationId)
    }

    @Test
    fun theDemoServerSurvivesARelaunchLikeARealOne() = runTest {
        val store = app.openmultisport.core.store.InMemorySecureStore()
        DemoBackend.attach(store)
        try {
            DemoBackend.requestSms("+420777123456")
            DemoBackend.confirmSms(DemoBackend.SMS_CODE, thisDevice)
            DemoBackend.assignVirtualAccess(thisDevice)
            DemoBackend.holdPhotoForReview()

            // The app is killed: memory gone, Keychain not.
            DemoBackend.simulateRelaunchForTest()
            DemoBackend.attach(store)

            assertEquals(thisDevice, DemoBackend.virtualAccessInstallationId)
            assertEquals(PhotoVerificationStatus.UNVERIFIED, DemoBackend.photoStatus)
        } finally {
            DemoBackend.detachForTest()
        }
    }

    private companion object {
        val DEVICE = app.openmultisport.core.model.DeviceInfo()
    }
}
