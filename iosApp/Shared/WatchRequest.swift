import Foundation

/// The one string the watch and the phone both have to agree on to ask for a
/// fresh snapshot on demand.
///
/// It lives in Swift rather than in Kotlin's `WatchSync` because it is specific
/// to WatchConnectivity - Android's Data Layer expresses the same idea as a
/// message path, and that already has a home in `WatchSync.DATA_PATH`. Both
/// Apple targets compile `iosApp/Shared`, so there is still exactly one
/// definition of it.
enum WatchRequest {
    static let key = "request"

    /// Which Apple Watch is speaking. An iPhone can be paired with several, and
    /// WatchConnectivity does not say which one a payload came from.
    static let deviceKey = "device"

    /// What the wearer calls that watch ("Ada's Apple Watch"), so the phone can
    /// name it when asking which watch should get the card.
    static let nameKey = "deviceName"

    /// Phone to watch, on a transfer: which watch it is for. Same string as
    /// Android's `WearKeys.TARGET_DEVICE`. A watch that is not the target
    /// ignores the hand-off.
    static let targetKey = "targetDevice"

    /// "Send me a fresh snapshot."
    static let snapshot = "snapshot"

    /// "I am still here, and I still have the card." Carries no data - the
    /// phone only needs to know the watch spoke, so that `recordWatchContact`
    /// keeps the 48-hour revoke window honest.
    static let checkIn = "checkin"

    /// Phone to watch. Its only job is to be delivered: the completion callback
    /// on the transfer is proof the watch received something, which is contact
    /// evidence that needs nobody to open an app.
    static let ping = "ping"

    static func isSnapshotRequest(_ payload: [String: Any]) -> Bool {
        payload[key] as? String == snapshot
    }

    static func isCheckIn(_ payload: [String: Any]) -> Bool {
        payload[key] as? String == checkIn
    }

    static func deviceId(_ payload: [String: Any]) -> String? {
        payload[deviceKey] as? String
    }

    static func deviceName(_ payload: [String: Any]) -> String? {
        payload[nameKey] as? String
    }

    static func target(_ payload: [String: Any]) -> String? {
        payload[targetKey] as? String
    }

    static func payload(_ kind: String, deviceId: String? = nil, deviceName: String? = nil) -> [String: Any] {
        var payload: [String: Any] = [key: kind]
        if let deviceId { payload[deviceKey] = deviceId }
        if let deviceName { payload[nameKey] = deviceName }
        return payload
    }
}

/// The app language the phone is speaking, riding along with every payload.
///
/// Swift-side rather than in `WatchSync`: only the two Swift ends read it, and
/// the watch treats it as the phone's standing choice rather than an
/// instruction - whatever arrived last wins, no stamp needed.
enum WatchLanguage {
    static let key = "appLanguage"
}
