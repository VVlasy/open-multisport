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
                    connectivity.activate()
                    await model.load()
                }
                // Every fresh snapshot goes straight to the watch.
                .onReceive(model.$snapshot.compactMap { $0 }) { snapshot in
                    connectivity.send(snapshot)
                }
        }
    }
}
