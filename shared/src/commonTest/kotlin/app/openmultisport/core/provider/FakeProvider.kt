package app.openmultisport.core.provider

import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.FailedVisit
import app.openmultisport.core.model.FailureReason
import app.openmultisport.core.model.Member
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.Session
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.model.UsageSummary
import app.openmultisport.core.model.Visit
import app.openmultisport.core.model.VisitStatus

/** A provider whose every call can be made to fail, to drive the client's edges. */
open class FakeProvider(
    override val capabilities: ProviderCapabilities = ProviderCapabilities(
        offlineCode = true,
        visitHistory = true,
        usageSummary = true,
        sessionRefresh = true,
    ),
) : SportsProvider {

    override val id = "fake"
    override val displayName = "Fake"

    var credential: CheckInCredential = CheckInCredential.Static(Symbology.QR, "code-1")
    var failCard: ProviderException? = null
    var failUsage: ProviderException? = null
    var failVisits: ProviderException? = null
    var failSignIn: ProviderException? = null
    var sessionExpiresAtMillis: Long? = null

    var cardLoads = 0
        private set
    var refreshes = 0
        private set
    var signOuts = 0
        private set

    override suspend fun signIn(request: SignInRequest): Session {
        failSignIn?.let { throw it }
        return Session("token-1", "refresh-1", sessionExpiresAtMillis)
    }

    override suspend fun refreshSession(session: Session): Session {
        refreshes++
        return session.copy(accessToken = "token-${refreshes + 1}", expiresAtMillis = sessionExpiresAtMillis)
    }

    override suspend fun loadMember(session: Session) = Member("m1", "Test", "User")

    override suspend fun loadCard(session: Session): Card {
        failCard?.let { throw it }
        cardLoads++
        return Card("c1", "Test User", "•••• 0001", CardStatus.ACTIVE, "Plan")
    }

    override suspend fun loadCredential(session: Session) = credential

    override suspend fun loadUsage(session: Session): UsageSummary {
        failUsage?.let { throw it }
        return UsageSummary(visitsUsed = 3, visitsAllowed = 8)
    }

    override suspend fun loadVisits(session: Session, page: Int, pageSize: Int): List<Visit> {
        failVisits?.let { throw it }
        return listOf(Visit("v1", "Gym", "Praha", 1_000, "Gym", VisitStatus.ACCEPTED))
    }

    override suspend fun signOut(session: Session) {
        signOuts++
    }

    var photoStatus: PhotoVerificationStatus? = null

    override suspend fun loadPhotoVerificationStatus(session: Session): PhotoVerificationStatus? = photoStatus

    /** What the reader says when asked; null is the quiet answer. */
    var failedVisit: FailedVisit? = null
    var failedVisitChecks = 0
        private set

    override suspend fun checkFailedVisit(session: Session): FailedVisit? {
        failedVisitChecks++
        return failedVisit
    }

    companion object {
        fun networkFailure() = ProviderException(FailureReason.NETWORK, "no connection")
    }

    /** The last consent pair the client sent - both, neither, and never one. */
    var lastConsents: Pair<Boolean?, Boolean?>? = null
        private set

    override suspend fun setNotificationConsents(session: Session, marketing: Boolean?, system: Boolean?) {
        lastConsents = marketing to system
    }
}
