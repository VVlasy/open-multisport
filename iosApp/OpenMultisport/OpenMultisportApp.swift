import Shared
import SwiftUI

@main
struct OpenMultisportApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = CardModel(client: CoreEnvironment.client)
    @StateObject private var connectivity = PhoneConnectivity.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(connectivity)
                .task {
                    // The session is already live - `AppDelegate` activated it
                    // at launch. This only points the request handler at what
                    // the user can see, so a refresh the watch asks for updates
                    // the screen too instead of quietly loading behind it.
                    connectivity.snapshotProvider = { [weak model] in
                        await model?.load(forceRefresh: true)
                        return await model?.snapshot
                    }
                    connectivity.onWatchContact = { [weak model] in
                        model?.client.recordWatchContact()
                    }
                    connectivity.activate()
                    await model.load()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.resume() } else { model.suspend() }
                }
                .onReceive(model.$snapshot.compactMap { $0 }) { snapshot in
                    // Handles both halves: sync while the card is on the phone,
                    // and cut the watch off if the server changed the device id
                    // the card is bound to.
                    connectivity.reconcile(snapshot)
                }
        }
    }
}
