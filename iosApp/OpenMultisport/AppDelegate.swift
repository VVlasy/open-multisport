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
        // Binds to Garmin Connect Mobile - only for a member who chose a
        // Garmin, as that is when Bluetooth is first asked for.
        GarminConnectivity.shared.activateIfChosen()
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

    // No open-URL method here on purpose: under the SwiftUI scene lifecycle
    // UIKit never calls it, and Garmin Connect Mobile's device-picker
    // callback was lost that way. It is `.onOpenURL` in OpenMultisportApp.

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
            // Costs nothing when the card is on the phone; when it is on the
            // watch this is the only thing keeping the 48-hour window fed.
            PhoneConnectivity.shared.pingWatch()

            if let snapshot = await PhoneConnectivity.shared.loadSnapshot(forceRefresh: true) {
                PhoneConnectivity.shared.reconcile(snapshot)
                // A Garmin holding the card has no internet of its own; this
                // refresh is what renews its 48-hour lease.
                GarminConnectivity.shared.reconcile(snapshot)
            }
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
    }
}
