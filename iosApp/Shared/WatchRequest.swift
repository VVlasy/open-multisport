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
    static let snapshot = "snapshot"

    static func isSnapshotRequest(_ payload: [String: Any]) -> Bool {
        payload[key] as? String == snapshot
    }

    static var payload: [String: Any] { [key: snapshot] }
}
