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
/// The watch is always a mirror of the phone: it never holds credentials and
/// never calls the API itself. A revoke or a sign-out from the phone blocks the
/// code; anything else leaves it on screen.
final class WatchConnectivityReceiver: NSObject, ObservableObject {

    static let shared = WatchConnectivityReceiver()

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
    /// Called on the main thread after any instruction from the phone that
    /// changes what the watch may show - mirror, revoke or sign-out. Readers
    /// pull the flags they need; nothing is inferred from which one it was.
    var onCustodyChange: (() -> Void)?
    /// Called when a newer holder photo arrives.
    var onAvatar: ((Data) -> Void)?
    /// Called when newer card artwork arrives.
    var onCardArt: ((Data) -> Void)?
    /// Called when a newer copy of the wallet - the person's own cards and the
    /// default card - arrives. Read it back with `cachedWallet()`.
    var onWallet: (() -> Void)?

    /// The snapshot now describes a different card than the cached one did;
    /// stale identity images were dropped and the display should reload from
    /// the (possibly now empty) cache.
    var onCardIdentityChanged: (() -> Void)?

    /// The watch holds one card at a time, so it does not need to key the photo
    /// by provider the way the phone does.
    private let avatarProviderId = "watch"

    /// Identifies this watch to the phone, for diagnostics. Every watch is a
    /// mirror, so the phone treats them alike.
    private var deviceId: String? {
        WKInterfaceDevice.current().identifierForVendor?.uuidString
    }

    /// The last photo the phone sent, from disk. Works with no phone nearby.
    func cachedAvatar() -> Data? {
        WatchAvatar.Cache.load(for: avatarProviderId)
    }

    func cachedCardArt() -> Data? {
        WatchAvatar.Cache.load(for: WatchCardArt.cacheKey)
    }

    /// The person's own cards and the default card, as the phone last sent
    /// them. Kept on disk so the list is there with no phone nearby. Not
    /// touched by a sign-out: these cards belong to no account.
    func cachedWallet() -> (cards: [LocalCard], defaultCard: String?, accountType: String?) {
        let defaults = UserDefaults.standard
        let cards = WatchWallet.decode(defaults.array(forKey: WatchWallet.cardsKey)) ?? []
        let defaultCard = defaults.string(forKey: WatchWallet.defaultKey).flatMap { $0.isEmpty ? nil : $0 }
        let accountType = defaults.string(forKey: WatchWallet.accountKey).flatMap { $0.isEmpty ? nil : $0 }
        return (cards, defaultCard, accountType)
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

    /// What a 1.2 watch kept to run on its own after a transfer: the account's
    /// credentials, its region, the device it last saw the card on and its own
    /// API session. Nothing reads them any more; they are deleted on launch so
    /// a password does not sit on the wrist with no use.
    private var legacyIndependenceURLs: [URL] {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ["credentials.json", "region.txt", "card_device.txt", "watch_session.json"]
            .map { base.appendingPathComponent($0) }
    }

    private var custodyStampURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("custody_stamp.txt")
    }

    private var stateURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("transfer_state.json")
    }

    /// Safe to call more than once - the app delegate calls it at launch, and
    /// the card model calls it again when the view comes up.
    func activate() {
        loadPersistedState()
        dropLegacyIndependence()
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

    /// Tells the phone the watch is alive, for the "last checked in" line in
    /// its Settings. Queued rather than live, so it works with the phone app
    /// closed.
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
        adoptLanguage(from: payload)
        adoptTheme(from: payload)
        adoptWallet(from: payload)
        // A preferences-only payload carries neither custody nor a card, and
        // has nothing more to say.
        guard payload[WatchSync.shared.CUSTODY_KEY] != nil || payload[WatchSync.shared.SNAPSHOT_KEY] != nil else {
            drainHeldTasks()
            return
        }
        let custodyAccepted = applyCustody(from: payload)



        // A snapshot is applied when its payload's instruction was fresh, or
        // when this watch is a plain mirror, for which phone snapshots are the
        // entire point. A revoked or signed-out watch takes a card only with a
        // newer instruction that says it may have one again - a stale queued
        // payload must not repaint a card the phone has withdrawn.
        let isMirror = !isRevoked && !isSignedOut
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
        // A payload with a fresh instruction always applies; plain mirrors
        // apply only forward in generated time.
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

        try? text.write(to: cacheURL, atomically: true, encoding: .utf8)
        onSnapshot?(snapshot)
        drainHeldTasks()
    }

    /// Applies the custody instruction a payload carries, if it is newer than
    /// the last one applied.
    ///
    /// Reordering is normal here: the application context is a single retained
    /// slot the system hands over whenever the watch next wakes, so a context
    /// written *before* a revoke is routinely delivered *after* it. The phone
    /// states the instruction outright and stamps it, and anything stale is
    /// dropped on the floor.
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
        case WatchSync.shared.SIGNED_OUT:
            // Everything goes. A revoke keeps the card so the watch can say
            // what happened to it; a sign-out has no account behind it, so the
            // face, the number and the code would all be claims about somebody
            // who is no longer signed in on the phone.
            try? FileManager.default.removeItem(at: cacheURL)
            WatchAvatar.Cache.delete(for: avatarProviderId)
            WatchAvatar.Cache.delete(for: WatchCardArt.cacheKey)
            persistState(revoked: false, acknowledged: false, signedOut: true, cardElsewhere: false, notSetUp: false)
            isRevoked = false
            isRevokeAcknowledged = false
            isSignedOut = true

        case "REVOKED":
            // A repeat revoke must not re-open a notice that has been read.
            // The phone re-sends the same one on every sync while the card
            // stays withdrawn; the news has not changed, so neither should the
            // screen.
            let acknowledged = isRevoked && isRevokeAcknowledged
            let reason = WatchSync.shared.reason(payload: payload)
            let elsewhere = reason == WatchSync.shared.REASON_CARD_ELSEWHERE
            let notSetUp = reason == WatchSync.shared.REASON_NOT_SET_UP
            persistState(
                revoked: true,
                acknowledged: acknowledged,
                signedOut: false,
                cardElsewhere: elsewhere,
                notSetUp: notSetUp
            )
            // The card itself stays: `canShowCode` refuses to draw a usable
            // code while revoked, and keeping the photo and number means the
            // screen can explain itself instead of going blank.
            isRevoked = true
            isRevokeAcknowledged = acknowledged
            isRevokedForCardElsewhere = elsewhere
            // A revoke is account news, not account loss: whoever was signed
            // out is signed in again to be sending it.
            isSignedOut = false
            isRevokedForNotSetUp = notSetUp

        default:
            // PHONE - the card is a mirror again, and stays on disk. A 1.2
            // phone's WATCH instruction lands here too: this version never
            // holds the card on its own, so it mirrors whatever it was sent.
            guard isRevoked || isSignedOut else { return true }
            persistState(revoked: false, acknowledged: false, signedOut: false, cardElsewhere: false, notSetUp: false)
            isRevoked = false
            isRevokeAcknowledged = false
            isSignedOut = false
        }

        onCustodyChange?()
        // The complication renders from the files this switch just rewrote,
        // and an instruction delivered by a background task never passes
        // through the app-launch reload - so a revoked or signed-out card kept
        // smiling from the watch face until the app was next opened.
        WidgetCenter.shared.reloadAllTimelines()
        return true
    }

    private func persistState(
        revoked: Bool,
        acknowledged: Bool,
        signedOut: Bool,
        cardElsewhere: Bool,
        notSetUp: Bool
    ) {
        let flags = [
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

    /// The phone's look, adopted the same way. `Appearance.theme`'s setter
    /// bumps the revision the watch app's root is keyed on.
    private func adoptTheme(from payload: [String: Any]) {
        guard let raw = payload[WatchTheme.key] as? String,
              let theme = AppTheme(rawValue: raw) else { return }
        Appearance.theme = theme
    }

    /// The phone's wallet, kept when it is newer than the copy here. Every
    /// payload carries the wallet as of when it was written, so a retained
    /// context replayed at launch is older than a preferences update that
    /// followed it, and must not bring back a card deleted in between.
    private func adoptWallet(from payload: [String: Any]) {
        guard let rows = payload[WatchWallet.cardsKey] as? [[String: String]] else { return }
        let stamp = (payload[WatchWallet.stampKey] as? Int64)
            ?? (payload[WatchWallet.stampKey] as? NSNumber)?.int64Value ?? 0
        let defaults = UserDefaults.standard
        let held = (defaults.object(forKey: WatchWallet.stampKey) as? NSNumber)?.int64Value ?? 0
        guard stamp >= held else { return }
        defaults.set(rows, forKey: WatchWallet.cardsKey)
        defaults.set(payload[WatchWallet.defaultKey] as? String ?? "", forKey: WatchWallet.defaultKey)
        defaults.set(payload[WatchWallet.accountKey] as? String ?? "", forKey: WatchWallet.accountKey)
        defaults.set(NSNumber(value: stamp), forKey: WatchWallet.stampKey)
        onWallet?()
    }

    private func dropLegacyIndependence() {
        for url in legacyIndependenceURLs {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

extension WatchConnectivityReceiver: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error {
            print("[watch-sync] activation failed: \(error)")
        }
        DispatchQueue.main.async {
            if self.pendingRefresh { self.requestRefresh() }
            // Every launch of the watch app is a contact worth recording.
            self.sendCheckIn()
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

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            guard session.isReachable else { return }
            if self.pendingRefresh { self.requestRefresh() }
            if self.pendingCheckIn { self.sendCheckIn() }
        }
    }
}
