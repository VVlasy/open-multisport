import Foundation
import WatchKit
import WidgetKit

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

    /// Best effort, and knowingly so.
    ///
    /// watchOS grants roughly one background task an hour to apps in the Dock,
    /// a few an hour with a complication on the active face, and on watchOS 26
    /// there are open reports of it never firing at all. That is useless for
    /// anything the user watches happen - see docs/WATCH.md - but it is exactly
    /// good enough for the 48-hour window, which only needs the watch to say
    /// hello occasionally over two days. If it fires, the window stays honest
    /// without anyone opening the app; if it does not, opening the app still
    /// does the job.
    static let checkInInterval: TimeInterval = 60 * 60

    func applicationDidFinishLaunching() {
        WatchConnectivityReceiver.shared.activate()
        Self.scheduleCheckIn()

        // The complication's timeline policy is `.never` - nothing on it
        // changes with time, so it never asks to be redrawn. That is right for
        // runtime, but it also means a complication already sitting on a face
        // keeps rendering the snapshot taken under whatever build placed it,
        // through app updates included. Launching is the one moment we know
        // something may have changed, so ask for a redraw then.
        WidgetCenter.shared.reloadAllTimelines()
        // The gallery keeps its own cache, separate from rendered timelines -
        // it is what feeds the complication picker on watchOS, and reloading
        // timelines alone leaves it showing whatever build it first met.
        WidgetCenter.shared.invalidateConfigurationRecommendations()
    }

    /// Every activation, not only cold launch: the watch app spends its life
    /// suspended, and an invalidation that waits for `didFinishLaunching` can
    /// wait days. Re-rendering two tiny widgets on wake costs nothing.
    func applicationDidBecomeActive() {
        WidgetCenter.shared.reloadAllTimelines()
        WidgetCenter.shared.invalidateConfigurationRecommendations()
    }

    static func scheduleCheckIn() {
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: Date(timeIntervalSinceNow: checkInInterval),
            userInfo: nil
        ) { error in
            if let error {
                print("[watch-sync] could not schedule a background check-in: \(error)")
            }
        }
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            switch task {
            case let connectivityTask as WKWatchConnectivityRefreshBackgroundTask:
                // Completed by the receiver, once the session says it has
                // nothing left to hand over.
                WatchConnectivityReceiver.shared.hold(connectivityTask)

            case let refreshTask as WKApplicationRefreshBackgroundTask:
                // The whole point of the wake: tell the phone we are still here,
                // then line up the next one.
                WatchConnectivityReceiver.shared.sendCheckIn()
                Self.scheduleCheckIn()
                refreshTask.setTaskCompletedWithSnapshot(false)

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
