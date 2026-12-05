import Shared
import SwiftUI

@main
struct OpenMultisportApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = CardModel(client: CoreEnvironment.client)
    @StateObject private var connectivity = PhoneConnectivity.shared
    @Environment(\.scenePhase) private var scenePhase

    /// Bumped when the language changes, and used as the root's identity: a
    /// `Text` resolves its string when it is built, so the tree has to be built
    /// again for a new language to reach the screen.
    @AppStorage("languageRevision") private var languageRevision = 0

    init() { Localization.apply() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(connectivity)
                // Dates, numbers and plurals follow the same choice the strings
                // do; without this a Czech app formats "2 September" the way
                // the phone would.
                .environment(\.locale, Localization.locale)
                .id(languageRevision)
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
                    // The id coming home after a reclaim rewrites the cached
                    // card; re-read it so the code appears the moment the
                    // watch has answered rather than at the next refresh.
                    connectivity.onInstallationReturned = { [weak model] in
                        guard let model, let cached = model.client.cachedSnapshot() else { return }
                        model.apply(cached)
                    }
                    // Every route out of an account passes through
                    // `model.signOut()`, so this is the one place the watch has
                    // to be told - and it is told before the session goes, so
                    // there is still a link to say it over.
                    model.willSignOut = { [weak connectivity] in
                        connectivity?.sendSignOut()
                        GarminConnectivity.shared.sendSignOut()
                    }
                    GarminConnectivity.shared.onCustodyChange = { [weak model] in
                        guard let model, let cached = model.client.cachedSnapshot() else { return }
                        model.apply(cached)
                    }
                    connectivity.activate()
                    await model.load()
                }
                // Garmin Connect Mobile answering the device picker. A SwiftUI
                // app runs the scene lifecycle, in which the UIKit delegate's
                // open-URL method is never called; this is where the URL
                // lands, on a cold launch too.
                .onOpenURL { url in
                    GarminConnectivity.shared.handle(url: url)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.resume()
                        // The Garmin link, made afresh: see refreshLink.
                        GarminConnectivity.shared.refreshLink()
                    } else {
                        model.suspend()
                    }
                }
                .onReceive(model.$snapshot.compactMap { $0 }) { snapshot in
                    // Handles both halves: sync while the card is on the phone,
                    // and cut the watch off if the server changed the device id
                    // the card is bound to. The Garmin gets its attestation
                    // from the same refresh.
                    connectivity.reconcile(snapshot)
                    GarminConnectivity.shared.reconcile(snapshot)
                }
        }
    }
}
