import Foundation
import WatchKit

/// Exists so WatchConnectivity is live before any UI is, and so the background
/// wake that delivers a payload is actually finished properly.
///
/// watchOS hands the app a `WKWatchConnectivityRefreshBackgroundTask` when data
/// arrives while the app is not on screen. With no delegate at all - which is
/// what this app had - that task is never completed: the app is charged for the
/// wake, delivery can be cut short, and the system throttles further wakes. It
/// is the reason the watch looked like it only ever updated while both apps
/// were open.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {

    func applicationDidFinishLaunching() {
        WatchConnectivityReceiver.shared.activate()
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            switch task {
            case let connectivityTask as WKWatchConnectivityRefreshBackgroundTask:
                // Completed by the receiver, once the session says it has
                // nothing left to hand over.
                WatchConnectivityReceiver.shared.hold(connectivityTask)

            case let snapshotTask as WKSnapshotRefreshBackgroundTask:
                snapshotTask.setTaskCompleted(
                    restoredDefaultState: true,
                    estimatedSnapshotExpiration: .distantFuture,
                    userInfo: nil
                )

            default:
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
