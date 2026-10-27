import Shared
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: CardModel
    @State private var unseenCount: Int = 0
    @State private var selectedTab = 0
    @State private var needsRegion = !CoreEnvironment.hasSelectedRegion
    @State private var showsLanguageOffer = false
    @State private var offeredLanguage: AppLanguage?
    @State private var showsThemeOffer = false
    @AppStorage("languageRevision") private var languageRevision = 0

    var body: some View {
        Group {
            if model.isSignedIn {
                TabView(selection: tabSelection) {
                    CardScreen()
                        .tabItem { Label("Card", systemImage: "qrcode") }
                        .tag(0)
                    NotificationsScreen(unseenCount: $unseenCount)
                        .tabItem { Label("Alerts", systemImage: "bell") }
                        .badge(unseenCount)
                        .tag(1)
                    SettingsScreen()
                        .tabItem { Label("Settings", systemImage: "gearshape") }
                        .tag(2)
                }
                .task { await refreshUnseenCount() }
            } else {
                SignInScreen()
            }
        }
        // A new session starts on the card. Remembering the tab across a launch
        // is right; resuming "wherever I was when I signed out" is not, and it
        // landed a fresh sign-in on Settings or Alerts rather than on the one
        // screen the app exists for.
        .onChange(of: model.isSignedIn) { _, signedIn in
            if signedIn { selectedTab = 0 }
            offerThemeIfNeeded()
        }
        // The photo is what the offer waits for, and it arrives with a
        // snapshot - the first one usually lands after this view does.
        .onReceive(model.$snapshot) { _ in offerThemeIfNeeded() }
        // First launch: choose a region before anything else. Picking one
        // selects the MultiSport backend for that country.
        .fullScreenCover(isPresented: $needsRegion) {
            RegionPickerScreen(onSelect: { code in
                CoreEnvironment.region = code
                CoreEnvironment.provider = .multisport
                model.replaceClient(CoreEnvironment.rebuildClient())
                needsRegion = false
                offerRegionLanguage(for: code)
                Task { await model.load() }
            })
            .interactiveDismissDisabled()
        }
        // Asked rather than done: somebody with a Czech card and an English
        // phone has chosen English on purpose, and a first launch that silently
        // answers in a language they did not pick is a worse greeting than a
        // question.
        .alert(offeredLanguage?.endonym ?? "", isPresented: $showsLanguageOffer) {
            Button("Switch") {
                guard let offered = offeredLanguage else { return }
                Localization.preference = offered.code
                Localization.apply()
                languageRevision += 1
            }
            Button("Keep \(Localization.effective.endonym)", role: .cancel) {}
        } message: {
            Text("Your card's region uses this language. Switch the app to it?")
        }
        .alert("Switch to the MultiSport look?", isPresented: $showsThemeOffer) {
            Button("Switch") {
                Appearance.theme = .multisport
                PhoneConnectivity.shared.sendPreferences()
            }
            Button("Keep current look", role: .cancel) {}
        } message: {
            Text("The app can look like the official MultiSport app: the same colours, the card first and the QR code on its own page. You can change this any time under Settings › Appearance.")
        }
    }

    /// Once per install, the MultiSport look is offered - but only to someone
    /// it is for: signed in to a real MultiSport account, with a photo on the
    /// card, so what they are shown is the card they know from the official
    /// app and not an empty frame. Never to the review account, which is Demo
    /// underneath; never after a choice was made in Settings; and the
    /// question is recorded as asked whichever way it is answered.
    private func offerThemeIfNeeded() {
        guard model.isSignedIn,
              !CoreEnvironment.isReviewMode,
              CoreEnvironment.provider == .multisport,
              !Appearance.wasOffered,
              !Appearance.hasChoice,
              !showsLanguageOffer,
              let snapshot = model.snapshot else { return }
        let account = snapshot.member?.id ?? snapshot.card.id
        let hasPhoto = snapshot.card.photoUrl != nil
            || AvatarStore.load(for: model.client.providerId, account: account) != nil
        guard hasPhoto else { return }
        Appearance.markOffered()
        showsThemeOffer = true
    }

    /// Refuses tab changes while the card belongs to another phone.
    ///
    /// The bar stays on screen - hiding it moved the layout and told the user
    /// nothing - but it does not navigate: that state has an undismissable
    /// sheet over it, and letting the tabs work would just offer a way around
    /// a question the app means you to answer. Setting the card up here, or
    /// signing out, are the two ways forward.
    ///
    /// Done as a binding rather than `.disabled(_:)` on the TabView, which
    /// propagates through the environment into the presented sheet and would
    /// have deadened the very buttons that are the way out.
    private var tabSelection: Binding<Int> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                guard !model.isRegisteredElsewhere else { return }
                selectedTab = newValue
            }
        )
    }

    /// Offers the region's own language, when the app has it and is not already
    /// speaking it. Nothing is offered to somebody who has already chosen.
    private func offerRegionLanguage(for regionCode: String) {
        guard Localization.preference == nil,
              let regional = Localization.language(forRegion: regionCode),
              regional != Localization.effective else { return }
        offeredLanguage = regional
        showsLanguageOffer = true
    }

    private func refreshUnseenCount() async {
        let count = (try? await model.client.fetchUnseenCount()) ?? 0
        unseenCount = Int(count)
    }
}

struct SignInScreen: View {
    @EnvironmentObject private var model: CardModel
    @State private var identifier = ""
    @State private var secret = ""
    @State private var error: String?
    @State private var isWorking = false
    @State private var showSettings = false
    /// This region's own sign-up page, when its address is known.
    private var signUpURL: URL? {
        guard let code = CoreEnvironment.region,
              let region = CoreEnvironment.regions.first(where: { $0.code == code }),
              !region.signUpUrl.isEmpty else { return nil }
        return URL(string: region.signUpUrl)
    }

    private enum Field { case identifier, secret }
    @FocusState private var focus: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image("LogoMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 76, height: 76)
                        Text("OpenMultisport")
                            .font(.title2.weight(.semibold))
                        Text("Your MultiSport code, on your wrist.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowBackground(Color.clear)
                }

                Section {
                    // `.username` and `.password` on adjacent fields are what
                    // makes iOS treat this as a login form: the QuickType bar
                    // appears with the key icon, and saved passwords are one
                    // tap away. Matching a *particular* site's saved login
                    // would need the Associated Domains entitlement plus an
                    // apple-app-site-association file on that site naming this
                    // app - which only MultiSport could publish.
                    TextField("Email", text: $identifier)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .identifier)
                        .onSubmit { focus = .secret }
                    SecureField("Password", text: $secret)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($focus, equals: .secret)
                        .onSubmit { Task { await submit() } }
                } header: {
                    Text("Sign in")
                } footer: {
                    // Only where the address for this region is known: a
                    // sign-up link that opens another country's portal is worse
                    // than no link at all.
                    if let url = signUpURL {
                        HStack {
                            Spacer()
                            Link(destination: url) {
                                HStack(spacing: 3) {
                                    Text("Don't have a MultiSport account?")
                                    Image(systemName: "arrow.up.right")
                                }
                                .font(.footnote)
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                if let error {
                    // Server bodies can run to five hundred characters of JSON.
                    // Whatever arrives here is set as a short sentence with an
                    // icon, in a row the layout can absorb - a red block that
                    // grows to fill the screen and shoves the button off it is
                    // not an error message, it is a fault report.
                    Label {
                        Text(error)
                            .font(.callout)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                    }
                    .foregroundStyle(.red)
                    .listRowBackground(Color.red.opacity(0.09))
                }

                Button {
                    Task { await submit() }
                } label: {
                    // An explicit image + text, not a Label: a Label inside a
                    // width-filling prominent button drops its icon under
                    // layout pressure on some devices, which is where the
                    // arrow went missing.
                    HStack(spacing: 6) {
                        if isWorking {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.right.circle.fill")
                            Text("Sign in")
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                // Empty fields are answered here rather than by the server,
                // which replies to them with `invalid_request` and a link to
                // OpenIddict's documentation.
                .disabled(isWorking || identifier.isEmpty || secret.isEmpty)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .disabled(identifier.isEmpty || isWorking)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image("AppMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 22, height: 22)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        Text("OpenMultisport")
                            .font(.headline)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsScreen()
            }
        }
    }

    private func submit() async {
        // The keyboard's Go key reaches this too, and it does not know the
        // button is disabled.
        guard !identifier.isEmpty, !secret.isEmpty else {
            error = "Enter your email and password."
            return
        }
        error = nil
        isWorking = true
        error = Self.localizedSignInError(await model.signIn(identifier: identifier, secret: secret))
        isWorking = false
    }

    /// The provider's sign-in sentences are composed in Kotlin, where the app's
    /// language switch cannot reach - and they are a fixed, known set. The
    /// known ones are re-said here in the app's language; anything novel passes
    /// through verbatim, because a verbatim oddity beats a confident sentence
    /// about something never seen.
    private static func localizedSignInError(_ message: String?) -> String? {
        switch message {
        case nil: return nil
        case "That email or password wasn't accepted.":
            return L("That email or password wasn't accepted.")
        case "Enter your email and password.":
            return L("Enter your email and password.")
        case "Too many attempts. Wait a moment and try again.":
            return L("Too many attempts. Wait a moment and try again.")
        case "MultiSport's server had a problem. Try again shortly.":
            return L("MultiSport's server had a problem. Try again shortly.")
        default: return message
        }
    }
}
