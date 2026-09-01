package app.openmultisport.core.provider.demo

import app.openmultisport.core.model.AssignAccessResult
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
    fun aFreshDemoAccountLandsTheCardOnTheDeviceThatAsksFirst() = runTest {
        val provider = provider()
        val session = provider.signIn(SignInRequest("demo@example.test", "x"))

        val credential = provider.loadCredential(session)

        assertIs<CheckInCredential.Multisport>(credential)
        assertEquals(thisDevice, credential.installationId)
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
        provider.loadCredential(session)
        assertEquals(PhotoVerificationStatus.VERIFIED, provider.loadPhotoVerificationStatus(session))

        provider.submitPhotoChange(session)
        assertEquals(PhotoVerificationStatus.UNVERIFIED, provider.loadPhotoVerificationStatus(session))

        DemoBackend.approvePhoto()
        assertEquals(PhotoVerificationStatus.VERIFIED, provider.loadPhotoVerificationStatus(session))

        DemoBackend.rejectPhoto()
        assertEquals(PhotoVerificationStatus.REJECTED, provider.loadPhotoVerificationStatus(session))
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

    private companion object {
        val DEVICE = app.openmultisport.core.model.DeviceInfo()
    }
}
