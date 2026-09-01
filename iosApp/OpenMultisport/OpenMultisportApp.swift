import Shared
import SwiftUI

@main
struct OpenMultisportApp: App {

    @StateObject private var model = CardModel(client: CoreEnvironment.makeClient())
    @StateObject private var connectivity = PhoneConnectivity.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(connectivity)
                .task {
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
                .onReceive(model.$snapshot.compactMap { $0 }) { snapshot in
                    // Only auto-sync when card is still on phone (not transferred).
                    guard model.client.cardLocation == .phone else { return }
                    connectivity.send(snapshot)
                }
        }
    }
}
