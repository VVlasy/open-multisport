import PhotosUI
import Shared
import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @State private var provider = CoreEnvironment.provider
    @State private var region = CoreEnvironment.region ?? "cz"
    @State private var marketingConsent = false
    @State private var systemConsent = false
    @State private var consentsLoaded = false
    @State private var showPhotoChange = false
    @State private var showRevokeConfirm = false
    @State private var showReclaimProgress = false
    @State private var showTransferProgress = false
    @State private var deviceMatching: String?
    @State private var currentInstallation: String?
    @State private var smsViaEmail: String?

    /// Ten taps on the installation id, the usual way in. Sticky once found,
    /// because making someone tap ten times twice is a joke that stops being
    /// funny immediately.
    @AppStorage("developerMode") private var developerMode = false
    /// Full brightness while the code is on screen. On by default - a dim
    /// screen is the most common reason a reader will not scan.
    @AppStorage("cardFullBrightness") private var cardFullBrightness = true
    @State private var developerTaps = 0
    @State private var developerAvatarItem: PhotosPickerItem?
    @State private var avatarRevision = 0
    /// The demo backend is a Kotlin singleton, so SwiftUI cannot observe it.
    /// Bumped by every demo control to redraw the state lines above them.
    @State private var demoRevision = 0

    /// Which device id the login uses. "copy" impersonates the registered
    /// device (read-only, QR immediately); "generate" mints a fresh id that must
    /// be claimed via card setup before it shows a code.
    @AppStorage("loginDeviceMode") private var loginDeviceMode = "generate"
    @State private var showCardSetup = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Full brightness on card screen", isOn: $cardFullBrightness)

                    if provider == .multisport {
                        Picker("Region", selection: $region) {
                            ForEach(CoreEnvironment.regions, id: \.code) { r in
                                Text(r.displayName).tag(r.code)
                            }
                        }
                        .onChange(of: region) { _, newValue in
                            Task {
                                // The session belongs to the old region's
                                // account - and so does the watch's copy of the
                                // card, so this has to go through the helper
                                // that revokes it, not model.signOut() alone.
                                await signOut()
                                CoreEnvironment.region = newValue
                                model.replaceClient(CoreEnvironment.rebuildClient())
                            }
                        }
                    }
                } header: {
                    Text("General")
                } footer: {
                    if provider == .multisport {
                        Text("The country your MultiSport account belongs to. Changing it signs you out.")
                    }
                }

                // Signed out, most of this page is dead controls - consents
                // and photos belong to an account, the watch belongs to a card.
                // What remains is what actually works: general preferences and
                // this device's own identity.
                if model.isSignedIn {
                    Section {
                        Toggle("Marketing", isOn: $marketingConsent)
                            .onChange(of: marketingConsent) { _, _ in saveConsents() }
                        Toggle("System", isOn: $systemConsent)
                            .onChange(of: systemConsent) { _, _ in saveConsents() }
                    } header: {
                        Text("Notifications")
                    } footer: {
                        Text("Controls which push notifications the backend sends.")
                    }

                    // No card on this device, no face to change - the call
                    // carries the installation id, and there isn't one.
                    if !model.needsCardSetup {
                        Section("Photo") {
                            Button {
                                showPhotoChange = true
                            } label: {
                                Label("Change photo", systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    }

                    watchSection
                }

                Section {
                    LabeledContent("Device matching") {
                        Text(deviceMatching ?? "…")
                    }
                    LabeledContent("This install") {
                        Text(CoreEnvironment.deviceId)
                            .font(.system(.caption2, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(perform: countDeveloperTap)
                    LabeledContent("Card registered to") {
                        Text(currentInstallation ?? "…")
                            .font(.system(.caption2, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    LabeledContent("SMS via email") {
                        Text(smsViaEmail ?? "…")
                    }
                    LabeledContent("This device") {
                        if model.isRegisteredElsewhere {
                            Text("Card is elsewhere").foregroundStyle(.red)
                        } else if model.needsCardSetup {
                            Text("Not set up").foregroundStyle(.orange)
                        } else if model.client.readDeviceBinding().installationId != nil {
                            Text("Holds the card").foregroundStyle(.green)
                        } else {
                            Text("Not yet seen").foregroundStyle(.secondary)
                        }
                    }

                    if model.needsCardSetup, model.isSignedIn {
                        Button {
                            showCardSetup = true
                        } label: {
                            Label("Set up card on this iPhone", systemImage: "iphone.badge.exclamationmark")
                        }
                    }
                } header: {
                    Text("Device registration")
                } footer: {
                    if model.isRegisteredElsewhere {
                        Text("The card is registered to another device, so this iPhone and its Apple Watch both stay dark. Setting it up here moves it, and the other device stops working.")
                    } else if model.needsCardSetup {
                        Text("This card has no virtual access on any device yet. Set it up here to get a code.")
                    }
                }

                if developerMode {
                    developerSection
                }

                if model.isSignedIn {
                    Section {
                        Button("Sign out", role: .destructive) {
                            Task { await signOut() }
                        }
                    } footer: {
                        if model.cardLocation == .watch {
                            Text("Signing out also revokes the card on your Apple Watch.")
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
            .sheet(isPresented: $showCardSetup) { CardSetupScreen() }
            .sheet(isPresented: $showReclaimProgress) {
                CustodyProgressSheet(handoff: .toPhone, onConfirm: performReclaim)
            }
            .sheet(isPresented: $showTransferProgress) {
                CustodyProgressSheet(handoff: .toWatch, onConfirm: performTransfer)
            }
            .task { await loadConsents() }
            .task { await loadDeviceInfo() }
            .alert("Revoke card from Apple Watch", isPresented: $showRevokeConfirm) {
                Button("Revoke from Watch", role: .destructive) { performRevoke() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The watch has been disconnected for over 48 hours. Revoking will block the QR code on the watch the next time it connects, and return the card to your phone.\n\nThis prevents duplicate cards on multiple devices.")
            }
        }
    }

    @ViewBuilder
    private var watchSection: some View {
        Section {
            LabeledContent("Watch app") {
                Text(connectivity.isWatchAppInstalled ? "Installed" : "Not installed")
            }
            LabeledContent("Watch app open") {
                Text(connectivity.isWatchReachable ? "Yes" : "No")
                    .foregroundStyle(connectivity.isWatchReachable ? .green : .secondary)
            }
            LabeledContent("Last checked in") {
                if let seen = connectivity.lastWatchContactAt {
                    Text(seen, format: .relative(presentation: .named))
                } else {
                    Text("Never")
                }
            }

            switch model.cardLocation {
            case .phone:
                LabeledContent("Card location") {
                    Text("iPhone")
                }
                Button {
                    showTransferProgress = true
                } label: {
                    Label {
                        Text("Transfer card to Watch")
                    } icon: {
                        TransferToWatchGlyph(size: 17)
                    }
                }
                .disabled(transferBlockedReason != nil)

            case .watch:
                LabeledContent("Card location") {
                    Text("Apple Watch").foregroundStyle(Color.accentColor)
                }
                LabeledContent("Last synced") {
                    if let synced = connectivity.lastSyncedAt {
                        Text(synced, format: .dateTime.hour().minute().second())
                    } else {
                        Text("Never")
                    }
                }

                Button {
                    showReclaimProgress = true
                } label: {
                    Label("Return card to phone", systemImage: "iphone")
                }

                if model.canRevokeFromWatch {
                    Button(role: .destructive) {
                        showRevokeConfirm = true
                    } label: {
                        Label("Revoke from watch (48h disconnected)", systemImage: "xmark.circle")
                    }
                }

            case .revoked:
                LabeledContent("Card location") {
                    Text("Revoked from Watch").foregroundStyle(.red)
                }
                Button {
                    model.reclaimToPhone()
                } label: {
                    Label("Return card to phone", systemImage: "iphone")
                }

            default:
                LabeledContent("Card location") {
                    Text("Unknown")
                }
            }
        } header: {
            Text("Apple Watch")
        } footer: {
            // A greyed-out button with no explanation is a dead end - but the
            // explanation belongs where a Form puts explanations, not floating
            // inside the button's own label.
            if let reason = transferBlockedReason, model.cardLocation == .phone {
                Text(reason)
            }
        }
    }

    @ViewBuilder
    private var developerSection: some View {
        Section {
            Picker("Backend", selection: $provider) {
                ForEach(ProviderChoice.allCases, id: \.self) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
            .onChange(of: provider) { _, newValue in
                CoreEnvironment.provider = newValue
                model.replaceClient(CoreEnvironment.rebuildClient())
                Task { await model.load() }
            }

            Picker("Login device id", selection: $loginDeviceMode) {
                Text("Generate new").tag("generate")
                Text("Copy from server").tag("copy")
            }
            .onChange(of: loginDeviceMode) { _, _ in
                // The binding records an id whose meaning depends on the mode:
                // in generate mode it is *this* install, in copy mode it is the
                // registered one. Carried across a switch it can never match
                // again, and the card would stay blocked for good.
                model.client.clearDeviceBinding()
                model.replaceClient(CoreEnvironment.rebuildClient())
                Task { await model.load(forceRefresh: true) }
            }

            Button {
                showCardSetup = true
            } label: {
                Label("Run card setup again", systemImage: "arrow.triangle.2.circlepath")
            }
            .tint(.orange)
        } header: {
            Text("Developer")
        } footer: {
            Text(loginDeviceMode == "generate"
                 ? "Generate new: this iPhone mints its own installation id and shows a code only once the card has been claimed for it, the way the official app behaves — one device at a time. Setting up moves the card here and stops the official app showing its QR until you set it up there again."
                 : "Copy from server: this iPhone reuses whichever installation id the card is already registered to, so a code appears at once and nothing on the server changes. Two devices then show the same code, which the real app never does.")
        }

        demoBackendSection

        Section {
            PhotosPicker(selection: $developerAvatarItem, matching: .images) {
                Label("Set avatar manually", systemImage: "person.crop.circle.badge.plus")
            }
            .onChange(of: developerAvatarItem) { _, item in
                Task { await setAvatar(from: item) }
            }

            if AvatarStore.load(for: model.client.providerId, account: model.accountId) != nil {
                Button("Clear stored avatar", role: .destructive) {
                    AvatarStore.delete(for: model.client.providerId)
                    WatchAvatar.Cache.delete(for: model.client.providerId)
                    avatarRevision += 1
                    pushToWatch()
                }
            }

            Button("Hide developer settings") { developerMode = false }
        } header: {
            Text("Avatar")
        } footer: {
            Text("Sets the photo this app shows and sends to the watch. It changes nothing on the server - use Change photo for that.")
        }
        .id(avatarRevision)
    }

    /// Plays the server, so every state the real one can put the app in is
    /// reachable without touching a real account: card on another device, card
    /// on none, photo in review, photo turned down.
    @ViewBuilder
    private var demoBackendSection: some View {
        if provider == .demo {
            Section {
                LabeledContent("Card") {
                    Text(DemoBackend.shared.describe(localInstallationId: CoreEnvironment.deviceId))
                }
                LabeledContent("Photo") { Text(demoPhotoLabel) }

                Button {
                    runDemo { DemoBackend.shared.moveCardToAnotherDevice() }
                } label: {
                    Label("Register card on another device", systemImage: "iphone.badge.exclamationmark")
                }

                Button {
                    runDemo { DemoBackend.shared.clearVirtualAccess() }
                } label: {
                    Label("Remove card from all devices", systemImage: "creditcard.trianglebadge.exclamationmark")
                }

                Button {
                    runDemo { DemoBackend.shared.approvePhoto() }
                } label: {
                    Label("Approve photo", systemImage: "checkmark.seal")
                }

                Button {
                    runDemo { DemoBackend.shared.holdPhotoForReview() }
                } label: {
                    Label("Put photo back in review", systemImage: "clock.badge.questionmark")
                }

                Button {
                    runDemo { DemoBackend.shared.rejectPhoto() }
                } label: {
                    Label("Reject photo", systemImage: "xmark.seal")
                }

                Button {
                    runDemo { DemoBackend.shared.refusePhotoChange = !DemoBackend.shared.refusePhotoChange }
                } label: {
                    Label(
                        DemoBackend.shared.refusePhotoChange
                            ? "Accept photo changes again"
                            : "Refuse the next photo change",
                        systemImage: "nosign"
                    )
                }

                Button(role: .destructive) {
                    runDemo { DemoBackend.shared.reset() }
                } label: {
                    Label("Reset demo account", systemImage: "arrow.counterclockwise")
                }
            } header: {
                Text("Demo backend")
            } footer: {
                Text("Drives the fake account the Demo backend serves, so the card and photo states can be checked without a real one. Card setup here takes any phone number and the code \(DemoBackend.shared.SMS_CODE).")
            }
            .id(demoRevision)
        }
    }

    /// Every demo control does the same two things: change the fake server,
    /// then make the app notice. The binding is re-read on the way through, so
    /// a card that moved retires the watch as it would in earnest.
    private func runDemo(_ change: @escaping () -> Void) {
        change()
        demoRevision += 1
        Task { await model.load(forceRefresh: true) }
    }

    private var demoPhotoLabel: String {
        switch DemoBackend.shared.photoStatus {
        case .verified: return "Approved"
        case .unverified: return "In review"
        case .rejected: return "Rejected"
        case .reverification: return "Re-verification"
        default: return "Unknown"
        }
    }

    private func countDeveloperTap() {
        guard !developerMode else { return }
        developerTaps += 1
        if developerTaps >= 10 {
            developerTaps = 0
            developerMode = true
        }
    }

    /// Stores the picked image locally and pushes it to the watch. Deliberately
    /// nothing to do with the server-side photo change, which burns a quota.
    private func setAvatar(from item: PhotosPickerItem?) async {
        guard let item,
              let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        AvatarStore.save(image, for: model.client.providerId, account: model.accountId)
        WatchAvatar.Cache.delete(for: model.client.providerId)
        avatarRevision += 1
        pushToWatch()
    }

    private func pushToWatch() {
        guard let snapshot = model.snapshot else { return }
        connectivity.reconcile(snapshot)
    }

    /// Why the transfer button is unavailable, or nil when it is fine.
    private var transferBlockedReason: String? {
        if !connectivity.isWatchAppInstalled {
            return "Install the watch app first: open the Watch app on this iPhone and turn on OpenMultisport."
        }
        // Deliberately no reachability requirement. The hand-off is queued and
        // guaranteed, and custody only moves when the watch confirms - so
        // starting it with the watch asleep is safe, and the progress sheet is
        // where the "open the app on your watch" prompt lives. Only the two
        // genuinely impossible cases stay disabled.
        if model.snapshot == nil {
            return "No card loaded yet. Pull to refresh on the Check in tab."
        }
        if model.needsCardSetup {
            return model.isRegisteredElsewhere
                ? "The card is registered to another device, so there is no code to put on the watch. Set it up on this iPhone first."
                : "The card is not set up on this iPhone yet, so there is no code to transfer."
        }
        return nil
    }

    private func performTransfer() {
        guard let snapshot = model.snapshot, !model.needsCardSetup else { return }
        // Pins the card to this watch. Null when it has not checked in yet;
        // the first check-in after the transfer fills it in.
        // Custody is not flipped here. `PhoneConnectivity` moves it only when
        // the watch confirms delivery - until then the card stays usable on
        // this phone, so a hand-off that never lands cannot strand it.
        let creds = model.client.storedCredentialsJson() ?? ""
        connectivity.sendTransfer(snapshot: snapshot, credentialsJson: creds)
    }

    /// Signing out has to take the card off the watch too: the watch holds
    /// credentials of its own, and leaving a usable card on a wrist after the
    /// account has been signed out on the phone is the one thing the custody
    /// rules exist to prevent.
    private func signOut() async {
        // Write the revoke before sending it: the payload is stamped from the
        // stored custody time, so sending first would ship the previous
        // change's stamp and the watch would discard it as stale.
        model.revokeFromWatch()
        connectivity.sendRevoke()
        // Local custody then resets, so signing in again starts clean. Nothing
        // is sent for this - the watch has already been told to revoke.
        model.reclaimToPhone()
        await model.signOut()
    }

    private func performRevoke() {
        model.revokeFromWatch()
        connectivity.sendRevoke()
    }

    private func performReclaim() {
        // Local custody flips at once - the phone is the authority, and making
        // it wait on a watch that might be in a drawer is how someone ends up
        // with a card they cannot use anywhere. The sheet then waits for the
        // watch to confirm it has let go, which is the part worth watching.
        model.reclaimToPhone()
        connectivity.sendReclaim()
    }

    private func loadConsents() async {
        guard !consentsLoaded else { return }
        guard let result = try? await model.client.loadNotificationConsents(),
              let consents = result.successOrNull as? NotificationConsents else { return }
        marketingConsent = consents.marketing
        systemConsent = consents.system
        consentsLoaded = true
    }

    private func saveConsents() {
        guard consentsLoaded else { return }
        Task {
            _ = try? await model.client.setNotificationConsents(
                marketing: marketingConsent,
                system: systemConsent
            )
        }
    }

    /// Which install the card is registered to, as far as this device knows
    /// without asking anyone: the id inside the card it last loaded, or failing
    /// that the binding it recorded. Both survive a restart, neither needs a
    /// network - and in generate mode this is the id to compare against
    /// `CoreEnvironment.deviceId`, not the same thing as it.
    private var registeredInstallationId: String? {
        if let snapshot = model.snapshot,
           let fromCard = model.client.credentialDeviceId(credential: snapshot.credential) {
            return fromCard
        }
        return model.client.readDeviceBinding().installationId
    }

    private func loadDeviceInfo() async {
        // From what the device already holds. Asking the server for this only
        // added a timeout and a caption explaining the fallback.
        currentInstallation = registeredInstallationId ?? "Not registered anywhere"

        guard model.isSignedIn else {
            deviceMatching = "Sign in required"
            smsViaEmail = "Sign in required"
            return
        }

        if let result = try? await model.client.checkMatchingDevice(),
           let info = result.successOrNull as? DeviceRegistrationInfo {
            let active = info.hasActiveRegistrations
            let matching = info.isMatching
            deviceMatching = matching ? "Matching" : (active ? "Active, not matching" : "No registrations")
        } else {
            deviceMatching = unreachableLabel
        }

        if let result = try? await model.client.isSmsViaEmailAllowed(),
           let allowed = result.successOrNull {
            smsViaEmail = allowed.boolValue ? "Allowed" : "Not allowed"
        } else {
            smsViaEmail = unreachableLabel
        }
    }

    /// Says why a value is missing rather than just that it is.
    private var unreachableLabel: String {
        if case .offline = model.status { return "Offline" }
        return "Needs connection"
    }
}
