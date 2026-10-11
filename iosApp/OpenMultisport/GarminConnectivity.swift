import Foundation
import Shared
import UIKit
import ConnectIQ
import CoreBluetooth

/// Phone side of the link to a Garmin watch, over Garmin Connect Mobile and
/// the Connect IQ Mobile SDK.
///
/// `PhoneConnectivity`'s twin for a different wrist, with what is different
/// about a Garmin shaping it - see docs/GARMIN.md:
///   - everything goes through Garmin Connect Mobile (GCM); no GCM, no Garmin
///   - iOS has no device list: GCM is asked to *show device selection*, calls
///     back through this app's URL scheme (`openmultisport-ciq`) with the
///     chosen devices, and they are kept in UserDefaults from then on
///   - nothing is retained on the watch's behalf; GCM queues a message it
///     cannot deliver, so every instruction is stamped and repeatable and a
///     hand-off is committed only on the watch's acknowledgement
///   - the watch has no internet, so the attestation after every refresh is
///     the only thing that renews its 48-hour lease
///
/// Needs, in the project: the ConnectIQ XCFramework (project.yml adds the
/// package), `-ObjC` in Other Linker Flags, `gcm-ciq` in
/// `LSApplicationQueriesSchemes`, and the `openmultisport-ciq` URL type.
final class GarminConnectivity: NSObject, ObservableObject {

    static let shared = GarminConnectivity()

    /// This app's URL scheme, for GCM to call back on. Must match the URL
    /// type in project.yml.
    static let urlScheme = "openmultisport-ciq"

    /// False until the SDK has answered whether GCM is there.
    @Published private(set) var isReady = false
    @Published private(set) var isConnectMobileInstalled = false
    @Published private(set) var devices: [GarminDevice] = []
    @Published private(set) var isTransferPending = false
    /// True from a reclaim until the watch has handed the id back: the
    /// watch keeps showing the code until it hears, and it hears only with
    /// its app open, so this can take a while.
    @Published private(set) var isReclaimPending = false
    @Published private(set) var lastContactAt: Date?
    /// Watches whose app status is being asked for right now: the sheet
    /// waits on this rather than calling a watch app-less too soon.
    @Published private(set) var probing = 0
    /// Whether iOS lets this app use Bluetooth at all. The card reaches a
    /// Garmin over the app's own Bluetooth link, not through Garmin Connect,
    /// so a refused permission is a watch that can never be reached.
    @Published private(set) var bluetoothDenied = false
    /// Whether the iPhone's Bluetooth is switched off altogether.
    @Published private(set) var bluetoothOff = false
    /// Watches Bluetooth's power and this app's permission for it. The SDK
    /// has a central of its own; this one only listens.
    private var bluetoothWatcher: CBCentralManager?
    /// Why the hand-off could not even be sent, in the member's words, or
    /// nil while it is on its way or has arrived. The watch's own answer -
    /// custody moving - is what settles a pending transfer; this speaks
    /// only for the sending.
    @Published private(set) var transferFailure: String?
    /// Garmin Connect said, of a connected watch that holds the card, that
    /// the watch app is no longer on it: the card cannot come back through
    /// it, and the way out is the forced removal. Only a definite answer
    /// sets it - no answer is not "removed".
    @Published private(set) var holderAppMissing = false
    /// When Garmin Connect last handed back a picked watch; the Card tab
    /// carries on into the hand-off from it. Read once with `consumePickerReturn`.
    @Published private(set) var pickerReturnedAt: Date?

    struct GarminDevice: Identifiable, Equatable {
        let id: UUID
        let name: String
        var connected: Bool
        var appInstalled: Bool
        /// Whether Garmin Connect has answered the question at all. No
        /// answer is not no: it says nothing while the watch is out of reach.
        var appChecked = false
    }

    /// A Garmin with the watch app, whatever its connection state right now.
    var hasWatchWithApp: Bool { devices.contains { $0.appInstalled } }

    private var sdkDevices: [UUID: IQDevice] = [:]
    /// The watch app's Connect IQ id. An `IQApp` in this SDK is an app *on a
    /// device*, so one is made per device from this, in `app(on:)`.
    private let appUuid: UUID
    private var didActivate = false

    private let defaults = UserDefaults.standard
    private let pendingStampKey = "garmin.pendingTransferStamp"
    private let pendingDeviceKey = "garmin.pendingTransferDevice"
    private let holderKey = "garmin.holderDevice"
    private let reclaimPendingKey = "garmin.reclaimPending"
    private let lastContactKey = "garmin.lastContactAt"
    private let devicesKey = "garmin.devices"
    private let activatedOnceKey = "garmin.activatedOnce"

    private override init() {
        appUuid = UUID(uuidString: Self.uuidString(from: GarminSync.shared.APP_ID))!
        super.init()
    }

    /// The watch app as installed on one device. The store id is only used
    /// to deep-link the Connect IQ Store, which this app never does, so the
    /// app id stands in for it.
    private func app(on device: IQDevice) -> IQApp {
        IQApp(uuid: appUuid, store: appUuid, device: device)
    }

    /// The watch app's page on the Connect IQ store, for a Garmin without
    /// it. Garmin's web store opens in the browser and hands the install to
    /// Garmin Connect; the SDK has no deep link of its own for an app page.
    static var storeURL: URL {
        URL(string: "https://apps.garmin.com/apps/" + uuidString(from: GarminSync.shared.APP_ID))!
    }

    /// A 32-hex Connect IQ app id, as a UUID string the SDK takes.
    private static func uuidString(from hex: String) -> String {
        let h = Array(hex)
        guard h.count == 32 else { return hex }
        return String(h[0..<8]) + "-" + String(h[8..<12]) + "-" + String(h[12..<16]) + "-" + String(h[16..<20]) + "-" + String(h[20..<32])
    }

    /// Whether this phone remembers Garmin watches from a picker run.
    static var hasRememberedDevices: Bool {
        !(UserDefaults.standard.array(forKey: "garmin.devices") ?? []).isEmpty
    }

    /// `activate()`, but only once the member has chosen Garmin: initialising
    /// the SDK opens Bluetooth, and iOS asks for permission then. An Apple
    /// Watch wearer never sees that prompt.
    func activateIfChosen() {
        // Once chosen, always: the Bluetooth prompt the gate exists for has
        // been answered, and a remembered Garmin is still a mirror and the
        // next hand-off's destination after the card came back.
        if WatchChoice.current == .garmin || defaults.bool(forKey: activatedOnceKey) { activate() }
    }

    /// The link to every remembered Garmin made afresh: registered again for
    /// events and asked again about the app. The SDK's link goes stale while
    /// the app sits in the background, and a hand-off then fails as "out of
    /// reach" until the app is killed and started again - this is the start
    /// again, without the kill. Called on every return to the foreground.
    func refreshLink() {
        guard didActivate, !sdkDevices.isEmpty else { return }
        print("[garmin-sync] link refreshed for \(sdkDevices.count) device(s)")
        for device in sdkDevices.values {
            ConnectIQ.sharedInstance().unregister(forDeviceEvents: device, delegate: self)
            ConnectIQ.sharedInstance().register(forDeviceEvents: device, delegate: self)
            probeApp(on: device)
        }
    }

    /// Whether the Garmin holding the card is connected right now; false
    /// when none holds it.
    var isHolderReachable: Bool {
        guard let holder = defaults.string(forKey: holderKey).flatMap(UUID.init(uuidString:)) else { return false }
        return devices.contains { $0.id == holder && $0.connected }
    }

    /// The card came back, or was taken back by force: every Garmin this
    /// phone knows is forgotten - the holder, the flags about it, the chosen
    /// kind, and Garmin Connect's picker memory - as a fresh install would
    /// have it. The next hand-off asks Garmin Connect again.
    func forgetHolder() {
        holderAppMissing = false
        forgetDevices()
        for key in [pendingStampKey, pendingDeviceKey, holderKey, reclaimPendingKey, devicesKey] {
            defaults.removeObject(forKey: key)
        }
        isTransferPending = false
        isReclaimPending = false
        transferFailure = nil
        UserDefaults.standard.removeObject(forKey: WatchChoice.key)
    }

    /// Binds to GCM. Safe to call more than once. Nothing visible happens
    /// when GCM is not installed: the flags stay false and the transfer sheet
    /// says there is no Garmin.
    func activate() {
        guard !didActivate else { return }
        didActivate = true
        defaults.set(true, forKey: activatedOnceKey)
        // The restoration identifier lets iOS relaunch the app in the
        // background on activity from a registered watch (with the
        // bluetooth-central background mode); the devices are re-registered
        // at launch below, which is all the SDK asks of an app for it.
        ConnectIQ.sharedInstance().initialize(withUrlScheme: Self.urlScheme, uiOverrideDelegate: nil, stateRestorationIdentifier: "app.openmultisport.ios.connectiq")
        isConnectMobileInstalled = UIApplication.shared.canOpenURL(URL(string: "gcm-ciq://")!)
        let bluetooth = CBManager.authorization
        bluetoothDenied = bluetooth == .denied || bluetooth == .restricted
        print("[garmin-sync] bluetooth authorization \(bluetooth.rawValue), Garmin Connect installed \(isConnectMobileInstalled)")
        bluetoothWatcher = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        isTransferPending = defaults.object(forKey: pendingStampKey) != nil
        isReclaimPending = defaults.bool(forKey: reclaimPendingKey)
        if let stored = defaults.object(forKey: lastContactKey) as? Date { lastContactAt = stored }
        restoreDevices()
        isReady = true
    }

    /// Asks GCM to show its device picker; the answer arrives in `handle(url:)`.
    /// What was remembered is forgotten first: choosing Garmin means asking
    /// Garmin Connect afresh, so a watch removed there - or an app removed
    /// from the watch - does not linger here.
    func chooseDevices() {
        activate()
        forgetDevices()
        ConnectIQ.sharedInstance().showDeviceSelection()
    }

    /// The URL GCM opens this app with after device selection.
    /// - Returns: whether the URL was ours.
    @discardableResult
    func handle(url: URL) -> Bool {
        guard url.scheme == Self.urlScheme else { return false }
        guard let picked = ConnectIQ.sharedInstance().parseDeviceSelectionResponse(from: url) as? [IQDevice] else { return true }
        for device in picked {
            sdkDevices[device.uuid] = device
            let status = ConnectIQ.sharedInstance().getDeviceStatus(device)
            print("[garmin-sync] picked \(device.friendlyName ?? "Garmin") \(device.uuid.uuidString): device status \(status.rawValue)")
            if !devices.contains(where: { $0.id == device.uuid }) {
                devices.append(GarminDevice(id: device.uuid, name: device.friendlyName ?? "Garmin", connected: status == .connected, appInstalled: false))
            }
            ConnectIQ.sharedInstance().register(forDeviceEvents: device, delegate: self)
            probeApp(on: device)
        }
        persistDevices()
        if !picked.isEmpty { pickerReturnedAt = Date() }
        return true
    }

    /// True once per picker return: whoever asks first carries on.
    func consumePickerReturn() -> Bool {
        guard pickerReturnedAt != nil else { return false }
        pickerReturnedAt = nil
        return true
    }

    /// Asks Garmin Connect whether the watch app is on the device. No answer
    /// is not no: it answers nothing while the watch is out of reach or still
    /// settling after a sync, so the question is put a few times, seconds
    /// apart, and `probing` holds the screens back until it is settled or
    /// given up on.
    private var probeGeneration: [UUID: Int] = [:]

    private func probeApp(on device: IQDevice, attempt: Int = 1) {
        if attempt == 1 { probing += 1 }
        let generation = (probeGeneration[device.uuid] ?? 0) + 1
        probeGeneration[device.uuid] = generation
        var answered = false
        // The SDK sometimes never answers at all - after Bluetooth was
        // toggled, say - and the screens would wait for ever: twenty
        // seconds, then the question is given up on as unanswered.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, !answered, self.probeGeneration[device.uuid] == generation else { return }
            print("[garmin-sync] app status on \(device.friendlyName ?? "Garmin"): no answer in 10 s")
            self.update(device.uuid) { $0.appChecked = false }
            self.probing = max(0, self.probing - 1)
        }
        ConnectIQ.sharedInstance().getAppStatus(app(on: device)) { [weak self] status in
            guard let self else { return }
            DispatchQueue.main.async { answered = true }
            let name = device.friendlyName ?? "Garmin"
            if let status {
                print("[garmin-sync] app status on \(name): installed=\(status.isInstalled) version=\(status.version)")
            } else {
                print("[garmin-sync] app status on \(name): no answer, attempt \(attempt)")
            }
            DispatchQueue.main.async {
                if status == nil, attempt < 4 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.probeApp(on: device, attempt: attempt + 1) }
                    return
                }
                self.update(device.uuid) {
                    $0.appInstalled = status?.isInstalled ?? false
                    $0.appChecked = status != nil
                }
                if let status, device.uuid.uuidString == self.defaults.string(forKey: self.holderKey) {
                    self.holderAppMissing = !status.isInstalled
                }
                self.probing = max(0, self.probing - 1)
            }
            if status?.isInstalled == true {
                ConnectIQ.sharedInstance().register(forAppMessages: self.app(on: device), delegate: self)
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout GarminDevice) -> Void) {
        devices = devices.map { device in
            var copy = device
            if copy.id == id { change(&copy) }
            return copy
        }
    }

    // MARK: - Sending

    /// The hand-off. Custody moves only on the watch's acknowledgement.
    @discardableResult
    func sendTransfer(snapshot: CardSnapshot, to device: GarminDevice) -> Bool {
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        guard var message = GarminSync.shared.encodeTransfer(snapshot: snapshot, custodyAtMillis: stamp, language: Localization.effective.code) else {
            return false
        }
        message.merge(cardDetails(for: snapshot)) { _, new in new }
        message.merge(verifyFields()) { _, new in new }
        defaults.set(stamp, forKey: pendingStampKey)
        defaults.set(device.id.uuidString, forKey: pendingDeviceKey)
        isTransferPending = true
        transferFailure = nil
        send(message, to: device.id) { [weak self] _, result in
            DispatchQueue.main.async { self?.noteTransferSend(result, to: device) }
        }
        return true
    }

    /// What Garmin Connect's SDK said about sending the hand-off, as a
    /// sentence the sheet can show - or nothing, when it went.
    private func noteTransferSend(_ result: IQSendMessageResult, to device: GarminDevice) {
        switch result.rawValue {
        case 0:
            transferFailure = nil
        case 3:
            transferFailure = String(format: L("%@ is out of reach. Bring it near this iPhone, check that it is connected in Garmin Connect, and try again."), device.name)
        case 4:
            transferFailure = String(format: L("Open Multisport is not on %@. Install it from the Connect IQ store and try again."), device.name)
        case 5:
            transferFailure = String(format: L("%@ is busy. Give it a moment and try again."), device.name)
        default:
            transferFailure = String(format: L("Garmin Connect could not deliver the card to %@ (error %d). Try again."), device.name, result.rawValue)
        }
    }

    /// The developer's reset: every Garmin this phone remembers, and every
    /// flag about one, forgotten - as a fresh install would have it. The
    /// watch itself is not told; it keeps whatever it holds.
    func resetConnection() {
        forgetDevices()
        for key in [pendingStampKey, pendingDeviceKey, holderKey, reclaimPendingKey, lastContactKey, devicesKey] {
            defaults.removeObject(forKey: key)
        }
        isTransferPending = false
        isReclaimPending = false
        lastContactAt = nil
        transferFailure = nil
    }

    /// The Garmin holding the card, by Garmin Connect's id for it.
    var holderDeviceId: String? { defaults.string(forKey: holderKey) }

    /// The return called off before the watch answered. The watch may still
    /// have taken the reclaim and be holding the id for us; its next
    /// statement then brings the id home and custody follows it.
    func cancelReclaim() {
        defaults.removeObject(forKey: reclaimPendingKey)
        isReclaimPending = false
    }

    func sendReclaim(stamp: Int64) {
        defaults.removeObject(forKey: pendingStampKey)
        defaults.removeObject(forKey: pendingDeviceKey)
        isTransferPending = false
        defaults.set(true, forKey: reclaimPendingKey)
        // The holder asked about the app again, now: a watch the app has
        // been removed from can never answer the reclaim, and the sheet
        // should say so rather than wait.
        if let holder = defaults.string(forKey: holderKey).flatMap(UUID.init(uuidString:)), let device = sdkDevices[holder] {
            probeApp(on: device)
        }
        isReclaimPending = true
        let client = CoreEnvironment.client
        let snapshot = client.cachedSnapshot()
        var message = GarminSync.shared.encodeSync(snapshot: snapshot, custodyAtMillis: stamp, language: Localization.effective.code, phoneHoldsInstallationId: client.installationId != nil)
        if let snapshot {
            message.merge(cardDetails(for: snapshot)) { _, new in new }
        }
        message.merge(verifyFields()) { _, new in new }
        send(message)
    }

    private func sendSync(_ snapshot: CardSnapshot) {
        let client = CoreEnvironment.client
        var message = GarminSync.shared.encodeSync(snapshot: snapshot, custodyAtMillis: client.custodyChangedAtMillis, language: Localization.effective.code, phoneHoldsInstallationId: client.installationId != nil)
        message.merge(cardDetails(for: snapshot)) { _, new in new }
        // No mirror on a Garmin: the sync carries no credential, so with the
        // card on the phone the watch shows where the code is and nothing
        // else. Tried, and dropped - the watch's view of the phone's reach
        // through Garmin Connect was never trustworthy enough for a code.
        message.merge(verifyFields()) { _, new in new }
        send(message)
    }


    /// When each picture last went to each watch. A watch that acknowledges
    /// a picture-only message before the next picture lands would otherwise
    /// ask for that one again.
    private var mediaSentAt: [String: Date] = [:]

    /// The photo and the art, each in a message of its own, once the watch
    /// has said it lacks them. Never with the hand-off itself: the pictures
    /// are fifteen kilobytes, the better part of a minute over the Connect
    /// IQ link, and the member is standing at a desk. The card goes first,
    /// small; the face follows while the sheet is already closed.
    private func sendMedia(for snapshot: CardSnapshot, to deviceId: UUID, photo: Bool, art: Bool) {
        for (wantPhoto, wantArt) in [(photo, false), (false, art)] where wantPhoto || wantArt {
            let key = "\(deviceId.uuidString)-\(wantPhoto ? "photo" : "art")"
            if let at = mediaSentAt[key], Date().timeIntervalSince(at) < 120 { continue }
            let fields = mediaFields(for: snapshot, photo: wantPhoto, art: wantArt)
            if fields.isEmpty { continue }
            mediaSentAt[key] = Date()
            var message: [String: Any] = ["protocol": Int(GarminSync.shared.PROTOCOL_VERSION)]
            message.merge(fields) { _, new in new }
            send(message, to: deviceId)
        }
    }

    /// The request the watch may make itself to check the registration, as
    /// the shared core's provider writes it down; empty when signed out.
    private func verifyFields() -> [String: Any] {
        var out: [String: Any] = [:]
        if let request = CoreEnvironment.client.garminVerification() {
            out[GarminSync.shared.VERIFY_KEY] = GarminSync.shared.encodeVerification(request: request)
        }
        // And the sign-in the watch makes itself once that token expires:
        // the member's credentials on the watch, by the member's choice.
        if let login = CoreEnvironment.client.garminSignIn() {
            out[GarminSync.shared.LOGIN_KEY] = GarminSync.shared.encodeSignIn(request: login)
        }
        return out
    }

    /// The profile's small print, with every message: the card's status by
    /// name, and the visits used and left this period.
    private func cardDetails(for snapshot: CardSnapshot) -> [String: Any] {
        var out: [String: Any] = ["cardStatus": snapshot.card.status.name]
        // The photo's standing too: a rejected or unchecked photo withholds
        // the code on the watch, as on the other watches.
        if let photo = snapshot.photoVerificationStatus?.name { out["photoStatus"] = photo }
        if let usage = snapshot.usage {
            out["visitsUsed"] = Int(usage.visitsUsed)
            if let remaining = usage.visitsRemaining { out["visitsRemaining"] = Int(truncating: remaining) }
        }
        return out
    }

    /// The photo and the card's art, whichever are asked for and at hand.
    private func mediaFields(for snapshot: CardSnapshot, photo: Bool, art: Bool) -> [String: Any] {
        var out: [String: Any] = [:]
        if photo { out.merge(photoFields(for: snapshot)) { _, new in new } }
        if art, let urlString = snapshot.card.imageUrl, let url = URL(string: urlString), let image = RemoteImageCache.load(for: url) {
            out.merge(GarminPhoto.artFields(for: image)) { _, new in new }
        }
        return out
    }

    /// The member's photo for the watch's card page, sourced the way the
    /// Apple Watch's is: the locally chosen avatar, else the card's own photo
    /// if the card screen has cached it. Never fetched from here - the sync
    /// after the screen has it carries it. Empty when there is none.
    private func photoFields(for snapshot: CardSnapshot) -> [String: Any] {
        let account = snapshot.member?.id ?? snapshot.card.id
        var image = AvatarStore.load(for: CoreEnvironment.client.providerId, account: account)
        if image == nil, let urlString = snapshot.card.photoUrl, let url = URL(string: urlString) {
            image = RemoteImageCache.load(for: url)
        }
        guard let image else { return [:] }
        return GarminPhoto.fields(for: image)
    }

    func sendRevoke(reason: String) {
        let client = CoreEnvironment.client
        send(GarminSync.shared.encodeRevoke(custodyAtMillis: Int64(Date().timeIntervalSince1970 * 1000), reason: reason, fingerprint: client.serverFingerprint, language: Localization.effective.code))
    }

    /// The member closed the sheet before the watch took the card: the
    /// hand-off is withdrawn. Garmin Connect may still deliver it, so the
    /// watch is told, with a stamp newer than the hand-off's, that the card
    /// is on the phone - and its stamp guard then drops the hand-off.
    func cancelTransfer() {
        let device = defaults.string(forKey: pendingDeviceKey).flatMap(UUID.init(uuidString:))
        defaults.removeObject(forKey: pendingStampKey)
        defaults.removeObject(forKey: pendingDeviceKey)
        isTransferPending = false
        let client = CoreEnvironment.client
        var message = GarminSync.shared.encodeSync(snapshot: client.cachedSnapshot(), custodyAtMillis: Int64(Date().timeIntervalSince1970 * 1000), language: Localization.effective.code, phoneHoldsInstallationId: client.installationId != nil)
        message.merge(verifyFields()) { _, new in new }
        send(message, to: device)
    }

    func sendSignOut() {
        defaults.removeObject(forKey: pendingStampKey)
        defaults.removeObject(forKey: pendingDeviceKey)
        defaults.removeObject(forKey: holderKey)
        defaults.removeObject(forKey: lastContactKey)
        defaults.removeObject(forKey: reclaimPendingKey)
        isTransferPending = false
        isReclaimPending = false
        lastContactAt = nil
        send(GarminSync.shared.encodeSignOut(custodyAtMillis: Int64(Date().timeIntervalSince1970 * 1000)))
    }

    /// The lease renewal, to the watch holding the card.
    func sendAttest() {
        let client = CoreEnvironment.client
        guard let attestation = client.attestation() else { return }
        var message = GarminSync.shared.encodeAttest(fingerprint: attestation.fingerprint, verifiedAtMillis: attestation.verifiedAtMillis, custodyAtMillis: client.custodyChangedAtMillis)
        // The profile's small print rides with every refresh, and so does the
        // request the watch may make itself, with the session as it stands.
        if let snapshot = client.cachedSnapshot() { message.merge(cardDetails(for: snapshot)) { _, new in new } }
        message.merge(verifyFields()) { _, new in new }
        send(message)
    }

    /// What every fresh snapshot goes through when a Garmin is in the
    /// picture. The device-binding verdict is the phone's
    /// (`PhoneConnectivity.reconcile` makes it); this only speaks to the
    /// Garmin about it.
    func reconcile(_ snapshot: CardSnapshot) {
        let client = CoreEnvironment.client
        guard client.isCardOnWatchOfKind(kind: .garmin, platformOwn: false) else {
            // Not this Garmin's card: the mirror's refresh while the phone
            // holds it, or the word that it went elsewhere - the sync either
            // way, so the watch never keeps a credential it should not.
            if hasWatchWithApp { sendSync(snapshot) }
            return
        }
        if client.isDeviceSuperseded {
            sendRevoke(reason: WatchSync.shared.REASON_CARD_ELSEWHERE)
            return
        }
        sendAttest()
    }

    /// To the holder, or to one named device; to every known Garmin with the app otherwise.
    private func send(_ message: [String: Any], to deviceId: UUID? = nil, onResult: ((IQDevice, IQSendMessageResult) -> Void)? = nil) {
        let target = deviceId ?? defaults.string(forKey: holderKey).flatMap(UUID.init(uuidString:))
        // The phone's developer mode rides with every message, the gate for
        // the watch's own diagnostics.
        var message = message
        message[WatchDeveloper.key] = WatchDeveloper.isOn
        for (id, device) in sdkDevices where target == nil || id == target {
            ConnectIQ.sharedInstance().sendMessage(message, to: app(on: device), progress: nil) { status in
                if status != .success {
                    print("[garmin-sync] send to \(device.friendlyName ?? "Garmin"): \(status.rawValue)")
                }
                onResult?(device, status)
            }
        }
    }

    // MARK: - Receiving

    private func handle(_ statement: GarminSyncWatchStatement, from device: IQDevice, wantsPhoto: Bool, wantsArt: Bool, isCheckIn: Bool) {
        noteContact()
        let client = CoreEnvironment.client
        // The watch has no face for its card page; give it the one the card
        // screen has, once, on its own.
        if wantsPhoto || wantsArt, let snapshot = client.cachedSnapshot() {
            sendMedia(for: snapshot, to: device.uuid, photo: wantsPhoto, art: wantsArt)
        }
        // A launch is answered: the attestation when this Garmin holds the
        // card - the lease, the recipe and the developer flag ride with it -
        // or the mirror's sync when the phone does.
        if isCheckIn {
            if client.isCardOnWatchOfKind(kind: .garmin, platformOwn: false) {
                sendAttest()
            } else if let snapshot = client.cachedSnapshot() {
                sendSync(snapshot)
            }
        }
        // The watch's own check met an expired token: sign in again through a
        // refresh, and the attestation that follows carries a fresh request.
        if statement.needsFreshVerification {
            Task {
                if let snapshot = await PhoneConnectivity.shared.loadSnapshot(forceRefresh: true) { self.reconcile(snapshot) }
            }
        }
        let pending = defaults.object(forKey: pendingStampKey) as? Int64 ?? 0
        if pending > 0, statement.custody == CardLocation.watch.name, statement.custodyAtMillis >= pending {
            if client.cardLocation == .phone {
                client.transferToWatchOfKind(watchDeviceId: statement.deviceId, watchKind: .garmin)
            }
            defaults.removeObject(forKey: pendingStampKey)
            defaults.removeObject(forKey: pendingDeviceKey)
            defaults.set(device.uuid.uuidString, forKey: holderKey)
            isTransferPending = false
            onCustodyChange?()
        }
        if let returned = statement.returnedInstallationId {
            if client.acceptReturnedInstallationId(installationId: returned) {
                // Custody follows the id: a return called off, then answered
                // by the watch after all, still ends with the card here.
                if client.cardLocation == .watch { client.reclaimToPhone() }
                defaults.removeObject(forKey: reclaimPendingKey)
                isReclaimPending = false
                onCustodyChange?()
                if let snapshot = client.cachedSnapshot() { sendSync(snapshot) }
                forgetHolder()
            } else {
                print("[garmin-sync] the watch returned an id that is not this phone's; ignoring")
            }
        }
        if statement.wantsSnapshot, let snapshot = client.cachedSnapshot() {
            reconcile(snapshot)
        }
        // A watch that still believes it holds a card the phone has taken
        // back - it was asleep for the reclaim, and hears only with its app
        // open - is told again, on this contact.
        if statement.custody == CardLocation.watch.name, client.cardLocation == .phone, !isTransferPending,
           let snapshot = client.cachedSnapshot() {
            sendSync(snapshot)
        }
    }

    /// Set by the UI so a hand-off or the id coming home redraws the screen.
    var onCustodyChange: (() -> Void)?

    private func noteContact() {
        let now = Date()
        defaults.set(now, forKey: lastContactKey)
        lastContactAt = now
        CoreEnvironment.client.recordWatchContact()
    }

    private func forgetDevices() {
        for device in sdkDevices.values {
            ConnectIQ.sharedInstance().unregister(forDeviceEvents: device, delegate: self)
            ConnectIQ.sharedInstance().unregister(forAppMessages: app(on: device), delegate: self)
        }
        sdkDevices = [:]
        devices = []
        persistDevices()
    }

    // MARK: - Persistence

    private func persistDevices() {
        let rows = devices.map { ["id": $0.id.uuidString, "name": $0.name] }
        defaults.set(rows, forKey: devicesKey)
    }

    private func restoreDevices() {
        guard let rows = defaults.array(forKey: devicesKey) as? [[String: String]] else { return }
        for row in rows {
            guard let idText = row["id"], let id = UUID(uuidString: idText),
                  let device = IQDevice(id: id, modelName: row["name"] ?? "Garmin", friendlyName: row["name"] ?? "Garmin")
            else { continue }
            sdkDevices[id] = device
            let status = ConnectIQ.sharedInstance().getDeviceStatus(device)
            devices.append(GarminDevice(id: id, name: row["name"] ?? "Garmin", connected: status == .connected, appInstalled: false))
            ConnectIQ.sharedInstance().register(forDeviceEvents: device, delegate: self)
            probeApp(on: device)
        }
    }
}

extension GarminConnectivity: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let wasOff = bluetoothOff
        bluetoothOff = central.state == .poweredOff
        bluetoothDenied = central.state == .unauthorized
        print("[garmin-sync] bluetooth state \(central.state.rawValue)")
        // Back on after being off: the SDK's own link does not always find
        // the watch again by itself, so every remembered Garmin is
        // registered afresh and asked again.
        if central.state == .poweredOn, wasOff {
            for device in sdkDevices.values {
                ConnectIQ.sharedInstance().unregister(forDeviceEvents: device, delegate: self)
                ConnectIQ.sharedInstance().register(forDeviceEvents: device, delegate: self)
                probeApp(on: device)
            }
        }
    }
}

extension GarminConnectivity: IQDeviceEventDelegate {
    func deviceStatusChanged(_ device: IQDevice, status: IQDeviceStatus) {
        print("[garmin-sync] \(device.friendlyName ?? "Garmin"): device status \(status.rawValue)")
        DispatchQueue.main.async {
            self.update(device.uuid) { $0.connected = status == .connected }
        }
        if status == .connected { probeApp(on: device) }
    }
}

extension GarminConnectivity: IQAppMessageDelegate {
    func receivedMessage(_ message: Any, from app: IQApp) {
        guard let payload = message as? [AnyHashable: Any],
              let statement = GarminSync.shared.decodeStatement(payload: payload) else { return }
        guard let device = app.device else { return }
        let wantsPhoto = (payload["hasPhoto"] as? Bool) == false
        let wantsArt = (payload["hasArt"] as? Bool) == false
        let isCheckIn = (payload["request"] as? String) == "checkin"
        DispatchQueue.main.async { self.handle(statement, from: device, wantsPhoto: wantsPhoto, wantsArt: wantsArt, isCheckIn: isCheckIn) }
    }
}

/// The Kotlin nested type, by the name the Objective-C bridge gives it.
typealias GarminSyncWatchStatement = GarminSync.WatchStatement
