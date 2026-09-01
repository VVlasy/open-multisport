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

    /// "Send me a fresh snapshot."
    static let snapshot = "snapshot"

    /// "I am still here, and I still have the card." Carries no data - the
    /// phone only needs to know the watch spoke, so that `recordWatchContact`
    /// keeps the 48-hour revoke window honest.
    static let checkIn = "checkin"

    static func isSnapshotRequest(_ payload: [String: Any]) -> Bool {
        payload[key] as? String == snapshot
    }

    static func isCheckIn(_ payload: [String: Any]) -> Bool {
        payload[key] as? String == checkIn
    }

    static var snapshotPayload: [String: Any] { [key: snapshot] }
    static var checkInPayload: [String: Any] { [key: checkIn] }
}
