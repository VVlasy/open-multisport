import Shared
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: CardModel
    @State private var unseenCount: Int = 0
    @State private var selectedTab = 0
    @State private var needsRegion = !CoreEnvironment.hasSelectedRegion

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
        // First launch: choose a region before anything else. Picking one
        // selects the MultiSport backend for that country.
        .fullScreenCover(isPresented: $needsRegion) {
            RegionPickerScreen(onSelect: { code in
                CoreEnvironment.region = code
                CoreEnvironment.provider = .multisport
                model.replaceClient(CoreEnvironment.rebuildClient())
                needsRegion = false
                Task { await model.load() }
            })
            .interactiveDismissDisabled()
        }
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
                    TextField("Email", text: $identifier)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $secret)
                        .textContentType(.password)
                } header: {
                    Text("Sign in")
                } footer: {
                    Text("Credentials go to the provider and the token is kept in the Keychain. Nothing is sent anywhere else.")
                }

                if let error {
                    Text(error).foregroundStyle(.red).font(.callout)
                }

                Button {
                    Task { await submit() }
                } label: {
                    Group {
                        if isWorking {
                            ProgressView()
                        } else {
                            Label("Sign in", systemImage: "arrow.right.circle.fill")
                                .font(.headline)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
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
        isWorking = true
        error = await model.signIn(identifier: identifier, secret: secret)
        isWorking = false
    }
}
