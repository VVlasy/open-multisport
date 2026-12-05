import BackgroundTasks
import Shared
import UIKit

/// Exists so WatchConnectivity is live before any UI is.
///
/// iOS launches the app in the background to deliver a watch payload, and that
/// launch never builds a SwiftUI scene - so activating the session from a
/// `.task` on a view means the delegate is not set when the payload lands, and
/// the watch's request times out. `didFinishLaunchingWithOptions` is the only
/// hook that runs on every launch, foreground or not, which is exactly what
/// Apple's guidance for `WCSession` asks for.
final class AppDelegate: NSObject, UIApplicationDelegate {

    /// Must match `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
    static let refreshTaskIdentifier = "app.openmultisport.ios.refresh"

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Before anything touches the shared client, which reads the store.
        FreshInstall.purgeKeychainIfReinstalled()

        PhoneConnectivity.shared.activate()
        // Binds to Garmin Connect Mobile - only once a Garmin has been
        // connected, because starting the SDK opens Bluetooth and iOS asks
        // for permission then. An Apple Watch wearer never sees that prompt.
        GarminConnectivity.shared.activateIfConnected()
        SpotlightIndex.index()

        // Registration has to happen before launch finishes, hence here.
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.refreshTaskIdentifier,
            using: nil
        ) { task in
            self.handleRefresh(task)
        }
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        scheduleRefresh()
    }

    /// Best effort by definition - the system decides if and when this runs, and
    /// how often, from how the app is actually used. Nothing depends on it: it
    /// only keeps the watch's copy from going stale while the phone app sits
    /// unopened for days.
    private func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("[watch-sync] could not schedule background refresh: \(error)")
        }
    }

    private func handleRefresh(_ task: BGTask) {
        scheduleRefresh() // always leave a successor behind

        let work = Task {
            if let snapshot = await PhoneConnectivity.shared.loadSnapshot(forceRefresh: true) {
                PhoneConnectivity.shared.reconcile(snapshot)
            }
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
    }
}
