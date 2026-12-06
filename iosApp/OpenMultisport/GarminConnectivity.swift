import Foundation
import Shared
import UIKit
import ConnectIQ
import CoreBluetooth

/// Phone side of the link to Garmin watches, over Garmin Connect Mobile and
/// the Connect IQ Mobile SDK.
///
/// Every Garmin with the app is a mirror, like the Apple Watch:
/// `PhoneConnectivity` makes the device-binding verdict for every snapshot
/// and hands the result here - a sync, a revoke or a sign-out - and this
/// sends the same to each Garmin. Nothing is handed over exclusively and
/// nothing comes back. See docs/GARMIN.md.
///
/// What is different about a Garmin:
///   - everything goes through Garmin Connect Mobile (GCM); no GCM, no Garmin
///   - iOS has no device list: GCM is asked to *show device selection*, calls
///     back through this app's URL scheme (`openmultisport-ciq`) with the
///     chosen devices, and they are kept in UserDefaults from then on
///   - nothing is retained on the watch's behalf; GCM queues a message it
///     cannot deliver, so every message is stamped and safe to repeat, and
///     the watch's check-in on launch is answered with the phone's current
///     state - which is how a watch that slept through a sign-out hears of it
///
/// Needs, in the project: the ConnectIQ XCFramework (project.yml adds the
/// package), `-ObjC` in Other Linker Flags, `gcm-ciq` in
/// `LSApplicationQueriesSchemes`, and the `openmultisport-ciq` URL type.
final class GarminConnectivity: NSObject, ObservableObject {

    static let shared = GarminConnectivity()

    /// This app's URL scheme, for GCM to call back on. Must match the URL
    /// type in project.yml.
    static let urlScheme = "openmultisport-ciq"

    /// False until activated; before that "no Garmin" means nothing.
    @Published private(set) var isReady = false
    @Published private(set) var isConnectMobileInstalled = false
    @Published private(set) var devices: [GarminDevice] = []
    @Published private(set) var lastContactAt: Date?
    /// Whether iOS lets this app use Bluetooth at all. The card reaches a
    /// Garmin over the SDK's own Bluetooth link, so a refused permission is
    /// a watch that can never be reached.
    @Published private(set) var bluetoothDenied = false
    /// Whether the iPhone's Bluetooth is switched off altogether.
    @Published private(set) var bluetoothOff = false
    /// Watches Bluetooth's power and this app's permission for it. The SDK
    /// has a central of its own; this one only listens.
    private var bluetoothWatcher: CBCentralManager?

    struct GarminDevice: Identifiable, Equatable {
        let id: UUID
        let name: String
        var connected: Bool
        var appInstalled: Bool
        /// Whether Garmin Connect has answered the question at all. No
        /// answer is not no: it says nothing while the watch is out of reach.
        var appChecked = false
    }

    private var sdkDevices: [UUID: IQDevice] = [:]
    /// The watch app's Connect IQ id. An `IQApp` in this SDK is an app *on a
    /// device*, so one is made per device from this, in `app(on:)`.
    private let appUuid: UUID
    private var didActivate = false

    private let defaults = UserDefaults.standard
    private let lastContactKey = "garmin.lastContactAt"
    private let devicesKey = "garmin.devices"
    /// Written by the single-device 1.3 betas. Cleared on activation; nothing reads them.
    private let legacyKeys = [
        "garmin.pendingTransferStamp", "garmin.pendingTransferDevice", "garmin.holderDevice",
        "garmin.reclaimPending", "garmin.activatedOnce",
    ]

    /// The last broadcast sync and when it went, so the same card is not
    /// queued on the watch again and again: Garmin Connect keeps each one
    /// for a watch whose app is closed.
    private var lastSync: (message: NSDictionary, at: Date)?
    private static let syncRepeatInterval: TimeInterval = 30 * 60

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

    /// Whether a Garmin has been connected through Garmin Connect's picker.
    var hasConnectedDevices: Bool {
        !(defaults.array(forKey: devicesKey) ?? []).isEmpty
    }

    /// `activate()`, but only once a Garmin has been connected: initialising
    /// the SDK opens Bluetooth, and iOS asks for permission then. An Apple
    /// Watch wearer never sees that prompt.
    func activateIfConnected() {
        if hasConnectedDevices { activate() }
    }

    /// Binds to GCM. Safe to call more than once.
    func activate() {
        guard !didActivate else { return }
        didActivate = true
        for key in legacyKeys { defaults.removeObject(forKey: key) }
        // The restoration identifier lets iOS relaunch the app in the
        // background on activity from a registered watch (with the
        // bluetooth-central background mode); the devices are re-registered
        // at launch below, which is all the SDK asks of an app for it.
        ConnectIQ.sharedInstance().initialize(withUrlScheme: Self.urlScheme, uiOverrideDelegate: nil, stateRestorationIdentifier: "app.openmultisport.ios.connectiq")
        isConnectMobileInstalled = UIApplication.shared.canOpenURL(URL(string: "gcm-ciq://")!)
        let bluetooth = CBManager.authorization
        bluetoothDenied = bluetooth == .denied || bluetooth == .restricted
        bluetoothWatcher = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        if let stored = defaults.object(forKey: lastContactKey) as? Date { lastContactAt = stored }
        restoreDevices()
        isReady = true
    }

    /// The link to every connected Garmin made afresh: registered again for
    /// events and asked again about the app. The SDK's link goes stale while
    /// the app sits in the background. Called on every return to the foreground.
    func refreshLink() {
        guard didActivate, !sdkDevices.isEmpty else { return }
        for device in sdkDevices.values {
            ConnectIQ.sharedInstance().unregister(forDeviceEvents: device, delegate: self)
            ConnectIQ.sharedInstance().register(forDeviceEvents: device, delegate: self)
            probeApp(on: device)
        }
    }

    /// Asks GCM to show its device picker; the answer arrives in `handle(url:)`.
    /// What was remembered is forgotten first, so a watch removed in Garmin
    /// Connect does not linger here.
    func chooseDevices() {
        activate()
        forgetDevices()
        ConnectIQ.sharedInstance().showDeviceSelection()
    }

    /// Forgets every Garmin. The watches are not told; a sign-out tells them.
    func disconnect() {
        forgetDevices()
        defaults.removeObject(forKey: lastContactKey)
        lastContactAt = nil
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
            if !devices.contains(where: { $0.id == device.uuid }) {
                devices.append(GarminDevice(id: device.uuid, name: device.friendlyName ?? "Garmin", connected: status == .connected, appInstalled: false))
            }
            ConnectIQ.sharedInstance().register(forDeviceEvents: device, delegate: self)
            probeApp(on: device)
        }
        persistDevices()
        return true
    }

    /// Asks Garmin Connect whether the watch app is on the device. No answer
    /// is not no: it answers nothing while the watch is out of reach, so the
    /// question is put a few times, seconds apart.
    private func probeApp(on device: IQDevice, attempt: Int = 1) {
        ConnectIQ.sharedInstance().getAppStatus(app(on: device)) { [weak self] status in
            guard let self else { return }
            DispatchQueue.main.async {
                if status == nil, attempt < 4 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.probeApp(on: device, attempt: attempt + 1) }
                    return
                }
                self.update(device.uuid) {
                    $0.appInstalled = status?.isInstalled ?? false
                    $0.appChecked = status != nil
                }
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

    private static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func syncMessage(_ snapshot: CardSnapshot) -> [String: Any] {
        GarminSync.shared.encodeSync(
            snapshot: snapshot,
            custodyAtMillis: CoreEnvironment.client.custodyChangedAtMillis,
            language: Localization.effective.code
        )
    }

    /// The card, to every connected Garmin. Called by `PhoneConnectivity`
    /// once the snapshot may reach the wrist - on every refresh, so a sync
    /// identical to one sent in the last half hour is skipped. A launch's
    /// check-in is answered regardless.
    func sendSync(_ snapshot: CardSnapshot) {
        guard didActivate, !sdkDevices.isEmpty else { return }
        let message = syncMessage(snapshot)
        let dictionary = message as NSDictionary
        if let last = lastSync, last.message.isEqual(dictionary),
           Date().timeIntervalSince(last.at) < Self.syncRepeatInterval { return }
        lastSync = (dictionary, Date())
        send(message)
    }

    /// The card is not usable here; every Garmin drops the id.
    func sendRevoke(reason: String, stamp: Int64) {
        lastSync = nil
        send(GarminSync.shared.encodeRevoke(custodyAtMillis: stamp, reason: reason, language: Localization.effective.code))
    }

    /// The account is gone; every Garmin keeps nothing.
    func sendSignOut(stamp: Int64) {
        lastSync = nil
        defaults.removeObject(forKey: lastContactKey)
        lastContactAt = nil
        send(GarminSync.shared.encodeSignOut(custodyAtMillis: stamp))
    }

    /// When each picture last went to each watch, so a quick second ask
    /// does not send it twice.
    private var mediaSentAt: [String: Date] = [:]

    /// The photo and the art, each in a message of its own, once the watch
    /// has said it lacks them. Never with the sync: the pictures are fifteen
    /// kilobytes, the better part of a minute over the Connect IQ link.
    private func sendMedia(for snapshot: CardSnapshot, to deviceId: UUID, photo: Bool, art: Bool) {
        for (wantPhoto, wantArt) in [(photo, false), (false, art)] where wantPhoto || wantArt {
            let key = "\(deviceId.uuidString)-\(wantPhoto ? "photo" : "art")"
            if let at = mediaSentAt[key], Date().timeIntervalSince(at) < 120 { continue }
            let fields = wantPhoto ? photoFields(for: snapshot) : artFields(for: snapshot)
            if fields.isEmpty { continue }
            mediaSentAt[key] = Date()
            var message: [String: Any] = [GarminSync.shared.PROTOCOL_KEY: Int(GarminSync.shared.PROTOCOL_VERSION)]
            message.merge(fields) { _, new in new }
            send(message, to: deviceId)
        }
    }

    private func artFields(for snapshot: CardSnapshot) -> [String: Any] {
        guard let urlString = snapshot.card.imageUrl, let url = URL(string: urlString),
              let image = RemoteImageCache.load(for: url) else { return [:] }
        return GarminPhoto.artFields(for: image)
    }

    /// The member's photo, sourced the way the Apple Watch's is: the locally
    /// chosen avatar, else the card's own photo if the card screen has cached
    /// it. Never fetched from here. Empty when there is none.
    private func photoFields(for snapshot: CardSnapshot) -> [String: Any] {
        let account = snapshot.member?.id ?? snapshot.card.id
        var image = AvatarStore.load(for: CoreEnvironment.client.providerId, account: account)
        if image == nil, let urlString = snapshot.card.photoUrl, let url = URL(string: urlString) {
            image = RemoteImageCache.load(for: url)
        }
        guard let image else { return [:] }
        return GarminPhoto.fields(for: image)
    }

    /// To one named device, or to every connected Garmin.
    private func send(_ message: [String: Any], to deviceId: UUID? = nil) {
        // The phone's developer mode rides with every message, the gate for
        // the watch's own diagnostics.
        var message = message
        message[GarminSync.shared.DEVELOPER_KEY] = UserDefaults.standard.bool(forKey: "developerMode")
        for (id, device) in sdkDevices where deviceId == nil || id == deviceId {
            ConnectIQ.sharedInstance().sendMessage(message, to: app(on: device), progress: nil) { status in
                if status != .success {
                    print("[garmin-sync] send to \(device.friendlyName ?? "Garmin"): \(status.rawValue)")
                }
            }
        }
    }

    // MARK: - Receiving

    private func handle(_ statement: GarminSyncWatchStatement, from device: IQDevice) {
        noteContact()
        let client = CoreEnvironment.client
        // The watch lacks the face or the art for its card page: each goes on
        // its own, after the card.
        if !statement.hasPhoto || !statement.hasArt, let snapshot = client.cachedSnapshot() {
            sendMedia(for: snapshot, to: device.uuid, photo: !statement.hasPhoto, art: !statement.hasArt)
        }
        if statement.isCheckIn || statement.wantsSnapshot {
            answer(device.uuid, refresh: statement.wantsSnapshot)
        }
    }

    /// A launch or a request, answered with the phone's state as it is now.
    private func answer(_ deviceId: UUID, refresh: Bool) {
        let client = CoreEnvironment.client
        guard client.isSignedIn else {
            send(GarminSync.shared.encodeSignOut(custodyAtMillis: Self.now), to: deviceId)
            return
        }
        if refresh {
            // The same verdict as every other snapshot; it reaches every
            // Garmin through `PhoneConnectivity`.
            PhoneConnectivity.shared.serveSnapshotRequest()
            return
        }
        guard let snapshot = client.cachedSnapshot() else { return }
        // The verdict decides sync or revoke and tells every watch; this one
        // is then answered directly, past the repeat guard.
        if PhoneConnectivity.shared.reconcile(snapshot) {
            send(syncMessage(snapshot), to: deviceId)
        }
    }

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
        // Back on after being off: the SDK's own link does not always find
        // the watch again by itself.
        if central.state == .poweredOn, wasOff { refreshLink() }
    }
}

extension GarminConnectivity: IQDeviceEventDelegate {
    func deviceStatusChanged(_ device: IQDevice, status: IQDeviceStatus) {
        DispatchQueue.main.async {
            self.update(device.uuid) { $0.connected = status == .connected }
        }
        if status == .connected { probeApp(on: device) }
    }
}

extension GarminConnectivity: IQAppMessageDelegate {
    func receivedMessage(_ message: Any, from app: IQApp) {
        guard let payload = message as? [AnyHashable: Any],
              let statement = GarminSync.shared.decodeStatement(payload: payload),
              let device = app.device else { return }
        DispatchQueue.main.async { self.handle(statement, from: device) }
    }
}

/// The Kotlin nested type, by the name the Objective-C bridge gives it.
typealias GarminSyncWatchStatement = GarminSync.WatchStatement
