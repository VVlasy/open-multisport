import Foundation
import Shared
import WatchConnectivity
import WidgetKit
import WatchKit

/// Watch side of the link.
///
/// Whatever arrives is written to disk immediately, so the card is on screen at
/// the next launch before WatchConnectivity has even activated. That is the
/// difference between a watch app that is useful at a turnstile and one that
/// spins.
///
/// When a transfer message arrives, the watch stores credentials for independent
/// API auth. When a revoke message arrives, the watch blocks QR display.
final class WatchConnectivityReceiver: NSObject, ObservableObject {

    static let shared = WatchConnectivityReceiver()

    @Published private(set) var isPhoneReachable = false

    /// False until the session has activated and reachability actually means
    /// something. Without it the watch flashes "phone not nearby" every launch.
    @Published private(set) var isSessionReady = false
    @Published private(set) var isTransferred = false
    @Published private(set) var isRevoked = false
    @Published private(set) var isRevokeAcknowledged = false
    /// True once the phone has said the account is gone. Nothing is kept in
    /// this state, so there is nothing for the screen to explain - only
    /// somewhere to point.
    @Published private(set) var isSignedOut = false
    /// True when the revoke arrived because the card was activated somewhere
    /// else, rather than because someone took it back from this watch. Two
    /// different sentences; the watch cannot tell them apart on its own.
    @Published private(set) var isRevokedForCardElsewhere = false
    /// True when the revoke said the card is not registered on any device yet -
    /// which is where the phone stands for the length of the setup wizard.
    @Published private(set) var isRevokedForNotSetUp = false

    /// Called on the main actor whenever a newer snapshot arrives.
    var onSnapshot: ((CardSnapshot) -> Void)?
    /// Called on the main thread after any custody change - transfer, reclaim
    /// or revoke. One callback rather than one per direction, because the pair
    /// this replaced was missing the transfer case entirely: the receiver
    /// flipped and the model, which copies these flags exactly once at start,
    /// never heard. Readers pull the flags they need; nothing is inferred from
    /// which callback fired.
    var onCustodyChange: (() -> Void)?
    /// Called when a newer holder photo arrives.
    var onAvatar: ((Data) -> Void)?
    /// Called when newer card artwork arrives.
    var onCardArt: ((Data) -> Void)?

    /// The snapshot now describes a different card than the cached one did;
    /// stale identity images were dropped and the display should reload from
    /// the (possibly now empty) cache.
    var onCardIdentityChanged: (() -> Void)?
    /// Called with (isPhoneReachable, isSessionReady) whenever either changes.
    var onReachabilityChange: ((Bool, Bool) -> Void)?
    /// The phone's developer mode changed, as last sent.
    var onDeveloperChange: ((Bool) -> Void)?

    /// The watch holds one card at a time, so it does not need to key the photo
    /// by provider the way the phone does.
    private let avatarProviderId = "watch"

    /// Identifies this watch to the phone, so a card handed to one watch is not
    /// silently picked up by another paired one. Stable per device for as long
    /// as the app stays installed - a reinstall looks like a different watch,
    /// which is the safe direction to be wrong in.
    private var deviceId: String? {
        WKInterfaceDevice.current().identifierForVendor?.uuidString
    }

    /// Asks the session directly rather than trusting the last delegate
    /// callback. `sessionReachabilityDidChange` is the normal way to hear about
    /// a phone going away, but it is a notification, not a guarantee - and a
    /// missed one would leave a code on screen that custody says to hide.
    var isPhoneReachableNow: Bool {
        session?.isReachable ?? false
    }

    /// Likewise for activation. If this were only ever set from the delegate
    /// and that callback were missed, the watch would sit in "do not know yet"
    /// forever - and "do not know" shows the code, so a missed callback would
    /// silently defeat the custody rule.
    var isSessionReadyNow: Bool {
        session?.activationState == .activated
    }

    /// The last photo the phone sent, from disk. Works with no phone nearby.
    func cachedAvatar() -> Data? {
        WatchAvatar.Cache.load(for: avatarProviderId)
    }

    /// The virtual-access device the card this watch holds is registered to.
    /// Kept so an independent watch can notice the registration moving without
    /// waiting for the phone to tell it.
    func storedCardDeviceId() -> String? {
        try? String(contentsOf: cardDeviceURL, encoding: .utf8)
    }

    func setCardDeviceId(_ deviceId: String) {
        try? deviceId.write(to: cardDeviceURL, atomically: true, encoding: .utf8)
    }

    func cachedCardArt() -> Data? {
        WatchAvatar.Cache.load(for: WatchCardArt.cacheKey)
    }

    private var session: WCSession?
    private var didRequestActivation = false

    /// The stamp of the newest custody instruction applied. Anything older is
    /// ignored, which is what makes this immune to delivery order - and the
    /// retained application context is nothing if not out of order.
    private var lastCustodyAtMillis: Int64 = 0

    /// Set when a refresh is wanted before the session can carry it, and
    /// retried the moment activation or reachability says it can.
    private var pendingRefresh = false
    private var pendingCheckIn = false

    /// Background wakes we have been handed but must not finish yet.
    private var heldTasks: [WKWatchConnectivityRefreshBackgroundTask] = []
    private var drainAttempts = 0

    private var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("snapshot.json")
    }

    private var credentialsURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("credentials.json")
    }

    private var regionURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("region.txt")
    }

    private var cardDeviceURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("card_device.txt")
    }

    private var custodyStampURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("custody_stamp.txt")
    }

    private var stateURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("transfer_state.json")
    }

    /// When the registration was last confirmed to be this watch's - by the
    /// transfer itself, by the phone's attestation, or by this watch's own
    /// refresh against the server. The 48-hour lease runs from here; see
    /// `WatchLease` in the shared core.
    private var leaseURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("lease_verified_at.txt")
    }

    /// Set once a verification found the server pointing at some other device
    /// than the id this watch holds.
    private var driftURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("lease_drift.txt")
    }

    /// The id on its way back to the phone after a reclaim. Moved here out of
    /// `card_device.txt` the moment the reclaim lands, so this watch no longer
    /// holds a usable card while the answer is in flight, and kept until a
    /// phone payload shows the card whole again - the phone saying it has the
    /// id. Re-queued on every activation until then, so a process death on
    /// either side loses nothing.
    private var returnOutboxURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("return_outbox.txt")
    }

    func storedLastVerifiedAt() -> Int64? {
        (try? String(contentsOf: leaseURL, encoding: .utf8)).flatMap { Int64($0) }
    }

    /// Forward only: a replayed older attestation must not shorten a lease a
    /// newer one has already extended.
    func renewLease(verifiedAt: Date) {
        renewLease(verifiedAtMillis: Int64(verifiedAt.timeIntervalSince1970 * 1000))
    }

    private func renewLease(verifiedAtMillis: Int64) {
        guard verifiedAtMillis > (storedLastVerifiedAt() ?? 0) else { return }
        try? String(verifiedAtMillis).write(to: leaseURL, atomically: true, encoding: .utf8)
    }

    func storedDrift() -> Bool {
        (try? String(contentsOf: driftURL, encoding: .utf8)) == "1"
    }

    func setDrift(_ drifted: Bool) {
        try? (drifted ? "1" : "0").write(to: driftURL, atomically: true, encoding: .utf8)
    }

    private func storedReturnOutbox() -> String? {
        try? String(contentsOf: returnOutboxURL, encoding: .utf8)
    }

    /// Replaces the installation id in the cached card with its fingerprint.
    /// The card stays - number, plan, face - so the screen can still say what
    /// it is; only what draws a code leaves.
    private func withholdCachedCard() {
        guard let cached = cachedSnapshot(),
              let credential = cached.credential as? CheckInCredentialMultisport else { return }
        let withheld = cached.doCopy(
            version: cached.version,
            generatedAtMillis: cached.generatedAtMillis,
            member: cached.member,
            card: cached.card,
            credential: credential.withheld(),
            usage: cached.usage,
            recentVisits: cached.recentVisits,
            photoVerificationStatus: cached.photoVerificationStatus
        )
        try? SnapshotCodec.shared.encode(snapshot: withheld).write(to: cacheURL, atomically: true, encoding: .utf8)
    }

    /// Safe to call more than once - the app delegate calls it at launch, and
    /// the card model calls it again when the view comes up.
    func activate() {
        loadPersistedState()
        guard WCSession.isSupported() else { return }
        guard !didRequestActivation else {
            // Already live; just re-read whatever the system is holding for us.
            if let session { handle(payload: session.receivedApplicationContext) }
            return
        }
        didRequestActivation = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session

        handle(payload: session.receivedApplicationContext)
    }

    /// Takes ownership of a background wake, to be completed once the session
    /// has nothing left to deliver.
    func hold(_ task: WKWatchConnectivityRefreshBackgroundTask) {
        DispatchQueue.main.async {
            self.heldTasks.append(task)
            self.drainHeldTasks()
        }
    }

    /// Completing a connectivity task early truncates delivery; never
    /// completing it gets the app throttled. So: wait for the session to go
    /// quiet, but not forever.
    private func drainHeldTasks() {
        guard !heldTasks.isEmpty else {
            drainAttempts = 0
            return
        }
        let settled = session?.activationState == .activated && session?.hasContentPending == false
        if !settled, drainAttempts < 20 {
            drainAttempts += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.drainHeldTasks()
            }
            return
        }
        let tasks = heldTasks
        heldTasks.removeAll()
        drainAttempts = 0
        tasks.forEach { $0.setTaskCompletedWithSnapshot(false) }
    }

    /// The last snapshot the watch saw, from disk. Works with no phone nearby.
    func cachedSnapshot() -> CardSnapshot? {
        guard let text = try? String(contentsOf: cacheURL, encoding: .utf8) else { return nil }
        return SnapshotCodec.shared.decode(text: text)
    }

    /// Stored credentials for independent API auth.
    func storedCredentials() -> String? {
        try? String(contentsOf: credentialsURL, encoding: .utf8)
    }

    /// The provider region the phone was signed in to, for the watch's own API
    /// calls. Defaults to the first region rather than failing outright.
    func storedRegion() -> String {
        (try? String(contentsOf: regionURL, encoding: .utf8)) ?? "cz"
    }

    /// Asks the phone for a fresh snapshot.
    ///
    /// `sendMessage` is the fast path and only works while the phone is
    /// reachable. When it is not, the request is queued instead: iOS launches
    /// the phone app in the background to deliver it, and the answer comes back
    /// as an application context this watch picks up on its own next wake. That
    /// round trip needs neither app to be on screen - which is the whole point.
    func requestRefresh() {
        guard let session, session.activationState == .activated else {
            pendingRefresh = true
            return
        }
        pendingRefresh = false

        guard session.isReachable else {
            queueRefresh(on: session)
            return
        }
        session.sendMessage(WatchRequest.payload(WatchRequest.snapshot, deviceId: deviceId), replyHandler: { [weak self] reply in
            self?.handle(payload: reply)
        }, errorHandler: { [weak self] error in
            print("[watch-sync] live refresh failed: \(error); queueing instead")
            guard let self, let session = self.session else { return }
            self.queueRefresh(on: session)
        })
    }

    /// Tells the phone the watch is alive and still holding the card.
    ///
    /// Nothing else does this once the card has been transferred: the watch
    /// stops asking for snapshots, so without a check-in the phone would never
    /// record contact - it would show the watch as disconnected the moment the
    /// display slept, and would offer to revoke a watch in daily use after 48
    /// hours. Queued rather than live, so it works with the phone app closed.
    func sendCheckIn() {
        guard let session, session.activationState == .activated else {
            pendingCheckIn = true
            return
        }
        pendingCheckIn = false
        queue(WatchRequest.payload(WatchRequest.checkIn, deviceId: deviceId), on: session)
    }

    private func queueRefresh(on session: WCSession) {
        queue(WatchRequest.payload(WatchRequest.snapshot, deviceId: deviceId), on: session)
    }

    /// Queues at most one outstanding request of each kind, so a watch that is
    /// out of range for a while does not hand the phone a backlog to answer.
    private func queue(_ request: [String: Any], on session: WCSession) {
        let kind = request[WatchRequest.key] as? String
        let alreadyQueued = session.outstandingUserInfoTransfers.contains {
            $0.userInfo[WatchRequest.key] as? String == kind
        }
        guard !alreadyQueued else { return }
        session.transferUserInfo(request)
    }

    /// Live and retained payloads go through the same door: the custody stamp
    /// already distinguishes current from stale, and does it correctly even
    /// when a retained context is *delivered* after a newer instruction.
    ///
    /// Always hops to the main queue first. Delegate callbacks arrive on a
    /// background queue while `activate()` calls this from the main thread -
    /// and `activationDidCompleteWith` re-handles the very context `activate()`
    /// just handled, concurrently. The stamp's check-then-set is only a
    /// defence if it runs on one queue; raced, two payloads can both pass the
    /// guard and land in either order.
    private func handle(payload: [String: Any]) {
        DispatchQueue.main.async { self.processOnMain(payload) }
    }

    /// The newest snapshot applied so far, by its own generation stamp - the
    /// forward-only guard for mirror snapshots racing their own replays.
    private var lastAppliedGeneratedAtMillis: Int64 = 0

    /// A payload that arrived through the CloudKit mirror rather than
    /// WatchConnectivity. Same pipeline, same custody-stamp ordering, same
    /// snapshot gate - the transport does not change the rules.

    private func processOnMain(_ payload: [String: Any]) {
        // The phone's developer mode rides with every payload; the wrist's
        // own diagnostics page sits behind the same gate.
        if let developer = payload[WatchDeveloper.key] as? Bool, developer != WatchDeveloper.isOn {
            WatchDeveloper.isOn = developer
            onDeveloperChange?(developer)
        }
        adoptLanguage(from: payload)

        // The phone vouching for the registration, fingerprint only. Not a
        // custody instruction - it carries the stored stamp, so the guard in
        // `applyCustody` rightly ignores it - and not a card either. Handled
        // on its own, before anything else is read into it.
        if WatchSync.shared.isAttest(payload: payload) {
            applyVerification(from: payload)
            drainHeldTasks()
            return
        }

        let custodyAccepted = applyCustody(from: payload)



        // The snapshot half is guarded the way the custody half is. The
        // retained application context is replayed on every activation, and
        // while the card is transferred the phone never rewrites it - so the
        // replay is the *pre-transfer* sync, and applying its snapshot as
        // phone-sourced re-pinned the device baseline and wiped the
        // card-elsewhere detection an independent watch relies on. A snapshot
        // is trusted when its payload's custody was fresh (a transfer's own
        // card), or when this watch is a plain mirror, for which phone
        // snapshots are the entire point.
        let isMirror = !isTransferred && !isRevoked && !isSignedOut
        guard custodyAccepted || isMirror else {
            drainHeldTasks()
            return
        }
        // The face rides with the card - and only as far as the card goes. It
        // used to be kept "whether or not the rest was usable", which let a
        // stale queued mirror payload repaint the previous account's photo
        // onto a signed-out watch.
        if let avatar = payload[WatchAvatar.key] as? Data, !avatar.isEmpty {
            WatchAvatar.Cache.save(avatar, for: avatarProviderId)
            onAvatar?(avatar)
        }
        if let art = payload[WatchCardArt.key] as? Data, !art.isEmpty {
            WatchAvatar.Cache.save(art, for: WatchCardArt.cacheKey)
            onCardArt?(art)
        }

        guard let text = payload[WatchSync.shared.SNAPSHOT_KEY] as? String else { return }
        let version = (payload[WatchSync.shared.VERSION_KEY] as? Int) ?? Int(WatchSync.shared.PROTOCOL_VERSION)
        guard version <= Int(WatchSync.shared.PROTOCOL_VERSION) else { return }
        guard let snapshot = SnapshotCodec.shared.decode(text: text) else { return }

        // Mirror snapshots race: a retained-context replay and a fresh
        // message answer can land in either order, and the older one arriving
        // second used to overwrite the newer on screen and on disk.
        // Custody-accepted payloads (a transfer's own card) always apply;
        // plain mirrors apply only forward in generated time.
        if !custodyAccepted, snapshot.generatedAtMillis < lastAppliedGeneratedAtMillis {
            drainHeldTasks()
            return
        }
        lastAppliedGeneratedAtMillis = snapshot.generatedAtMillis

        // A different card is a different face. The cached avatar and card art
        // belong to the card they arrived with; when the snapshot's identity
        // changes - a sign-out raced by a quick sign-in leaves the stamped
        // wipe stale and rejected, so it never ran - the old account's images
        // must not dress the new account's card. Only the pieces this payload
        // did NOT just deliver are dropped; fresh ones above stay.
        if let oldText = try? String(contentsOf: cacheURL, encoding: .utf8),
           let old = SnapshotCodec.shared.decode(text: oldText),
           old.card.id != snapshot.card.id {
            if payload[WatchAvatar.key] == nil {
                WatchAvatar.Cache.delete(for: avatarProviderId)
            }
            if payload[WatchCardArt.key] == nil {
                WatchAvatar.Cache.delete(for: WatchCardArt.cacheKey)
            }
            onCardIdentityChanged?()
        }

        // A card arriving whole with custody on the phone is the phone saying
        // it holds the id again: the copy kept for the reclaim answer can go.
        if snapshot.credential is CheckInCredentialMultisport,
           WatchSync.shared.custody(payload: payload) == CardLocation.phone.name {
            try? FileManager.default.removeItem(at: returnOutboxURL)
        }

        try? text.write(to: cacheURL, atomically: true, encoding: .utf8)
        onSnapshot?(snapshot)
        drainHeldTasks()
    }

    /// What the phone's fingerprint says about the id this watch holds. A
    /// match renews the 48-hour lease from the phone's verification time -
    /// not from now, which only says when the payload happened to arrive. A
    /// mismatch means the registration moved on without this watch.
    private func applyVerification(from payload: [String: Any]) {
        guard let held = storedCardDeviceId() else { return }
        guard let verdict = WatchSync.shared.verifies(payload: payload, heldInstallationId: held) else { return }
        if verdict.boolValue {
            let verifiedAt = WatchSync.shared.verifiedAt(payload: payload)?.int64Value
                ?? Int64(Date().timeIntervalSince1970 * 1000)
            renewLease(verifiedAtMillis: verifiedAt)
            setDrift(false)
        } else {
            setDrift(true)
        }
        onCustodyChange?()
    }

    /// Hands the id back to the phone, if one is waiting in the outbox.
    ///
    /// Queued rather than live, so it lands with the phone app closed - and
    /// at most once in flight. Called on every activation as well as from
    /// the reclaim itself, so a return the system dropped is tried again.
    private func sendReturnIfPending() {
        guard let session, session.activationState == .activated,
              let returning = storedReturnOutbox(), !returning.isEmpty else { return }
        var payload = WatchRequest.payload(WatchRequest.returnId, deviceId: deviceId)
        payload[WatchSync.shared.RETURNED_ID_KEY] = returning
        queue(payload, on: session)
    }

    /// Applies the custody instruction a payload carries, if it is newer than
    /// the last one applied.
    ///
    /// Custody used to be worked out from what a message contained - a plain
    /// snapshot meant the phone held the card, a transfer key meant the watch
    /// did. That cannot survive reordering, and reordering is normal here: the
    /// application context is a single retained slot the system hands over
    /// whenever the watch next wakes, so a context written *before* a transfer
    /// is routinely delivered *after* it. The phone now states custody outright
    /// and stamps it, and anything stale is dropped on the floor.
    /// - Returns: whether the payload's custody was fresh and applied; stale
    ///   or absent custody returns false, and the caller treats the rest of
    ///   that payload with matching suspicion.
    @discardableResult
    private func applyCustody(from payload: [String: Any]) -> Bool {
        guard let custody = WatchSync.shared.custody(payload: payload),
              let stamp = WatchSync.shared.custodyAt(payload: payload)?.int64Value,
              stamp > lastCustodyAtMillis else { return false }

        lastCustodyAtMillis = stamp
        try? String(stamp).write(to: custodyStampURL, atomically: true, encoding: .utf8)

        switch custody {
        case "WATCH":
            if let creds = WatchSync.shared.credentials(payload: payload), !creds.isEmpty {
                try? creds.write(to: credentialsURL, atomically: true, encoding: .utf8)
            }
            // The phone's session, where WatchFileStore looks for one: the
            // client renews it from the credentials once it expires, but
            // will not make one from nothing.
            if let session = payload[WatchSession.key] as? String, !session.isEmpty {
                try? session.write(to: Self.sessionURL, atomically: true, encoding: .utf8)
            }
            if let region = WatchSync.shared.region(payload: payload), !region.isEmpty {
                try? region.write(to: regionURL, atomically: true, encoding: .utf8)
            }
            // The hand-off itself is the first verification: the phone
            // confirmed the registration when it built the card it is
            // handing over. The lease runs from that snapshot's time.
            let verifiedAt = (payload[WatchSync.shared.SNAPSHOT_KEY] as? String)
                .flatMap { SnapshotCodec.shared.decode(text: $0) }?.generatedAtMillis ?? stamp
            try? String(verifiedAt).write(to: leaseURL, atomically: true, encoding: .utf8)
            setDrift(false)
            try? FileManager.default.removeItem(at: returnOutboxURL)
            persistState(transferred: true, revoked: false, acknowledged: false, signedOut: false, cardElsewhere: false, notSetUp: false)
            isTransferred = true
            isRevoked = false
            isRevokeAcknowledged = false
            isSignedOut = false

        case WatchSync.shared.SIGNED_OUT:
            // Everything goes. A revoke keeps the card so the watch can say
            // what happened to it; a sign-out has no account behind it, so the
            // face, the number and the code would all be claims about somebody
            // who is no longer signed in on the phone.
            clearCredentials()
            try? FileManager.default.removeItem(at: cacheURL)
            try? FileManager.default.removeItem(at: regionURL)
            try? FileManager.default.removeItem(at: cardDeviceURL)
            try? FileManager.default.removeItem(at: leaseURL)
            try? FileManager.default.removeItem(at: returnOutboxURL)
            WatchAvatar.Cache.delete(for: avatarProviderId)
            WatchAvatar.Cache.delete(for: WatchCardArt.cacheKey)
            persistState(transferred: false, revoked: false, acknowledged: false, signedOut: true, cardElsewhere: false, notSetUp: false)
            isTransferred = false
            isRevoked = false
            isRevokeAcknowledged = false
            isSignedOut = true

        case "REVOKED":
            // A repeat revoke must not re-open a notice that has been read.
            //
            // The phone re-sends one whenever a watch it does not recognise
            // speaks up - and a reinstalled watch has a new identity, so it
            // earns one on every single check-in. Resetting the acknowledgement
            // each time turned "Try again" into a loop: ask, get told the card
            // is gone, dismiss, ask again, get told again. The news has not
            // changed, so neither should the screen.
            let acknowledged = isRevoked && isRevokeAcknowledged
            let reason = WatchSync.shared.reason(payload: payload)
            let elsewhere = reason == WatchSync.shared.REASON_CARD_ELSEWHERE
            let notSetUp = reason == WatchSync.shared.REASON_NOT_SET_UP
            persistState(
                transferred: false,
                revoked: true,
                acknowledged: acknowledged,
                signedOut: false,
                cardElsewhere: elsewhere,
                notSetUp: notSetUp
            )
            // Credentials go - a revoked watch must not reach the API on its
            // own. The card itself stays: `canShowCode` refuses to draw a
            // usable code while revoked, and keeping the photo and number
            // means the screen can explain itself instead of going blank.
            // The id goes too: a revoke is the phone giving up on this watch,
            // and the id it held is lost with it - the phone mints a new one
            // at its next setup.
            clearCredentials()
            try? FileManager.default.removeItem(at: regionURL)
            try? FileManager.default.removeItem(at: cardDeviceURL)
            try? FileManager.default.removeItem(at: leaseURL)
            try? FileManager.default.removeItem(at: returnOutboxURL)
            withholdCachedCard()
            isTransferred = false
            isRevoked = true
            isRevokeAcknowledged = acknowledged
            isRevokedForCardElsewhere = elsewhere
            // A revoke is account news, not account loss: whoever was signed
            // out is signed in again to be sending it.
            isSignedOut = false
            isRevokedForNotSetUp = notSetUp

        default: // PHONE - the card is a mirror again, and stays on disk.
            guard isTransferred || isRevoked || isSignedOut else { return true }
            clearCredentials()
            if isTransferred {
                // The reclaim. The id this watch held goes back to the phone
                // - into the outbox first, so a death between here and the
                // acknowledgement loses nothing - and the cached card is left
                // with the fingerprint only: from this moment the watch is a
                // mirror with nothing of its own to draw.
                if let held = storedCardDeviceId(), !held.isEmpty {
                    try? held.write(to: returnOutboxURL, atomically: true, encoding: .utf8)
                }
                try? FileManager.default.removeItem(at: cardDeviceURL)
                try? FileManager.default.removeItem(at: leaseURL)
                withholdCachedCard()
                sendReturnIfPending()
            }
            persistState(transferred: false, revoked: false, acknowledged: false, signedOut: false, cardElsewhere: false, notSetUp: false)
            isTransferred = false
            isRevoked = false
            isRevokeAcknowledged = false
            isSignedOut = false
        }

        onCustodyChange?()
        // The complication renders from the files this switch just rewrote,
        // and a custody change delivered by a background task never passes
        // through the app-launch reload - so a revoked or signed-out card kept
        // smiling from the watch face until the app was next opened.
        WidgetCenter.shared.reloadAllTimelines()
        return true
    }

    private func persistState(
        transferred: Bool,
        revoked: Bool,
        acknowledged: Bool,
        signedOut: Bool,
        cardElsewhere: Bool,
        notSetUp: Bool
    ) {
        let flags = [
            transferred ? "transferred" : "",
            revoked ? "revoked" : "",
            acknowledged ? "acknowledged" : "",
            signedOut ? "signedout" : "",
            cardElsewhere ? "elsewhere" : "",
            notSetUp ? "notsetup" : "",
        ]
        try? flags.joined(separator: "|").write(to: stateURL, atomically: true, encoding: .utf8)
    }

    /// Remembers that the wearer has already read the removal notice, so it is
    /// shown once rather than at every launch for as long as the state lasts.
    func acknowledgeRevoke() {
        isRevokeAcknowledged = true
        persistState(
            transferred: isTransferred,
            revoked: isRevoked,
            acknowledged: true,
            signedOut: isSignedOut,
            cardElsewhere: isRevokedForCardElsewhere,
            notSetUp: isRevokedForNotSetUp
        )
    }

    private func loadPersistedState() {
        // The stamp loads unconditionally. It is written before the state file,
        // so a crash between the two writes must not come back with stamp zero
        // and let an old queued instruction reapply.
        lastCustodyAtMillis = (try? String(contentsOf: custodyStampURL, encoding: .utf8))
            .flatMap { Int64($0) } ?? 0
        guard let state = try? String(contentsOf: stateURL, encoding: .utf8) else { return }
        isTransferred = state.contains("transferred")
        isRevoked = state.contains("revoked")
        isRevokeAcknowledged = state.contains("acknowledged")
        isSignedOut = state.contains("signedout")
        isRevokedForCardElsewhere = state.contains("elsewhere")
        isRevokedForNotSetUp = state.contains("notsetup")
    }

    /// The phone's language choice, adopted as this watch's own.
    ///
    /// Applied and persisted the moment it changes, and the UI is rebuilt via
    /// the same revision key the phone uses - a language is not custody, so
    /// last-in wins and nothing is stamped.
    private func adoptLanguage(from payload: [String: Any]) {
        guard let code = payload[WatchLanguage.key] as? String, !code.isEmpty,
              Localization.preference != code else { return }
        Localization.preference = code
        Localization.apply()
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: "languageRevision") + 1, forKey: "languageRevision")
    }

    private func clearCredentials() {
        try? FileManager.default.removeItem(at: credentialsURL)
        try? FileManager.default.removeItem(at: Self.sessionURL)
    }

    /// The session file WatchFileStore reads and writes.
    static var sessionURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("watch_session.json")
    }
}

extension WatchConnectivityReceiver: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error {
            print("[watch-sync] activation failed: \(error)")
        }
        DispatchQueue.main.async {
            self.isSessionReady = (state == .activated)
            self.isPhoneReachable = session.isReachable
            self.onReachabilityChange?(self.isPhoneReachable, self.isSessionReady)
            if self.pendingRefresh { self.requestRefresh() }
            // Every launch of the watch app is a contact worth recording.
            self.sendCheckIn()
            // And an id still owed to the phone is owed again.
            self.sendReturnIfPending()
            self.drainHeldTasks()
        }
        handle(payload: session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(payload: applicationContext)
        // `handle` bails early on a revoke or an unusable payload, so finish any
        // held wake from here rather than from inside it.
        DispatchQueue.main.async { self.drainHeldTasks() }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handle(payload: userInfo)
        DispatchQueue.main.async { self.drainHeldTasks() }
    }

    /// The live copy of an instruction, sent while this app is reachable: the
    /// same pipeline, and the stamp guard drops it if the queued copy got in
    /// first.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(payload: message)
        DispatchQueue.main.async { self.drainHeldTasks() }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPhoneReachable = session.isReachable
            self.onReachabilityChange?(self.isPhoneReachable, self.isSessionReady)
            guard session.isReachable else { return }
            if self.pendingRefresh { self.requestRefresh() }
            if self.pendingCheckIn { self.sendCheckIn() }
        }
    }
}
