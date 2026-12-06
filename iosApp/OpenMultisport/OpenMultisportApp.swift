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
    /// The chosen look. A plain string so the Settings picker can bind to the
    /// same key; `Appearance.theme` reads it for code that is not a view.
    @AppStorage(Appearance.key) private var appThemeRaw = AppTheme.default.rawValue

    private var appTheme: AppTheme { AppTheme(rawValue: appThemeRaw) ?? .default }

    init() {
        Localization.apply()
        DebugExport.syncTracing()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(connectivity)
                // Dates, numbers and plurals follow the same choice the strings
                // do; without this a Czech app formats "2 September" the way
                // the phone would.
                .environment(\.locale, Localization.locale)
                .environment(\.appTheme, appTheme)
                // The MultiSport look is light whatever the phone is set to,
                // and wears the brand blue; the project's own look follows the
                // system and the asset catalogue's accent.
                .preferredColorScheme(appTheme == .multisport ? .light : nil)
                .tint(appTheme == .multisport ? MultisportPalette.blue : nil)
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
                    // Every route out of an account passes through
                    // `model.signOut()`, so this is the one place the watch has
                    // to be told - and it is told before the session goes, so
                    // there is still a link to say it over.
                    model.willSignOut = { [weak connectivity] in
                        connectivity?.sendSignOut()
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
                    // the card is bound to.
                    connectivity.reconcile(snapshot)
                }
        }
    }
}
