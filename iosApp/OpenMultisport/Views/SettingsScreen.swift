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
    @State private var showTransferConfirm = false
    @State private var showRevokeConfirm = false
    @State private var showReclaimConfirm = false
    @State private var deviceMatching: String?
    @State private var currentInstallation: String?
    @State private var smsViaEmail: String?
    @State private var installationIsLocal = false

    /// Ten taps on the installation id, the usual way in. Sticky once found,
    /// because making someone tap ten times twice is a joke that stops being
    /// funny immediately.
    @AppStorage("developerMode") private var developerMode = false
    @State private var developerTaps = 0
    @State private var developerAvatarItem: PhotosPickerItem?
    @State private var avatarRevision = 0

    var body: some View {
        NavigationStack {
            Form {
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

                    if provider == .multisport {
                        Picker("Region", selection: $region) {
                            ForEach(CoreEnvironment.regions, id: \.code) { r in
                                Text(r.displayName).tag(r.code)
                            }
                        }
                        .onChange(of: region) { _, newValue in
                            CoreEnvironment.region = newValue
                            model.replaceClient(CoreEnvironment.rebuildClient())
                            // The session belongs to the old region's account.
                            Task { await model.signOut() }
                        }
                    }
                } header: {
                    Text("Provider")
                } footer: {
                    if provider == .multisport {
                        Text("The country your MultiSport account belongs to. Changing it signs you out.")
                    }
                }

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

                Section("Photo") {
                    Button {
                        showPhotoChange = true
                    } label: {
                        Label("Change Photo", systemImage: "person.crop.circle.badge.plus")
                    }
                }

                watchSection

                Section {
                    LabeledContent("Device matching") {
                        Text(deviceMatching ?? "…")
                    }
                    LabeledContent("Installation ID") {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(currentInstallation ?? "…")
                                .font(.system(.caption2, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if installationIsLocal {
                                Text("stored on this device")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(perform: countDeveloperTap)
                    LabeledContent("SMS via email") {
                        Text(smsViaEmail ?? "…")
                    }
                    LabeledContent("This device") {
                        if model.isDeviceSuperseded {
                            Text("Superseded").foregroundStyle(.red)
                        } else if model.client.readDeviceBinding().installationId != nil {
                            Text("Registered").foregroundStyle(.green)
                        } else {
                            Text("Not yet seen").foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Device Registration")
                } footer: {
                    if model.isDeviceSuperseded {
                        Text("This card was activated on another device, so this iPhone and its Apple Watch have both stopped showing the code. Activate the card on this iPhone again, or sign out.")
                    }
                }

                if developerMode {
                    developerSection
                }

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
            .navigationTitle("Settings")
            .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
            .task { await loadConsents() }
            .task { await loadDeviceInfo() }
            .alert("Transfer card to Apple Watch", isPresented: $showTransferConfirm) {
                Button("Transfer to Watch", role: .destructive) { performTransfer() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("After transfer, the QR code will only appear on your phone once the watch has checked in. Your watch will work independently and can show the code without the phone.\n\nIf you lose connection for over 48 hours, you can revoke the card from the watch remotely.")
            }
            .confirmationDialog(
                "Revoke card from Apple Watch",
                isPresented: $showRevokeConfirm,
                titleVisibility: .visible
            ) {
                Button("Revoke from Watch", role: .destructive) { performRevoke() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The watch has been disconnected for over 48 hours. Revoking will block the QR code on the watch the next time it connects, and return the card to your phone.\n\nThis prevents duplicate cards on multiple devices.")
            }
            .confirmationDialog(
                "Return card to phone",
                isPresented: $showReclaimConfirm,
                titleVisibility: .visible
            ) {
                Button("Return to Phone") { performReclaim() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The card will return to your phone and the watch will stop showing the QR code when it next connects.")
            }
        }
    }

    @ViewBuilder
    private var watchSection: some View {
        Section("Apple Watch") {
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
                    Label("Phone", systemImage: "iphone")
                }
                Button {
                    showTransferConfirm = true
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Transfer card to Watch", systemImage: "applewatch.radiowaves.left.and.right")
                        // A greyed-out button with no explanation is a dead end.
                        if let reason = transferBlockedReason {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
                .disabled(transferBlockedReason != nil)

            case .watch:
                LabeledContent("Card location") {
                    Label("Apple Watch", systemImage: "applewatch")
                        .foregroundStyle(Color.accentColor)
                }
                LabeledContent("Last synced") {
                    if let synced = connectivity.lastSyncedAt {
                        Text(synced, format: .dateTime.hour().minute().second())
                    } else {
                        Text("Never")
                    }
                }

                Button {
                    showReclaimConfirm = true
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
                    Label("Revoked from Watch", systemImage: "xmark.circle")
                        .foregroundStyle(.red)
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
        }
    }

    @ViewBuilder
    private var developerSection: some View {
        Section {
            PhotosPicker(selection: $developerAvatarItem, matching: .images) {
                Label("Set avatar manually", systemImage: "person.crop.circle.badge.plus")
            }
            .onChange(of: developerAvatarItem) { _, item in
                Task { await setAvatar(from: item) }
            }

            if AvatarStore.load(for: model.client.providerId) != nil {
                Button("Clear stored avatar", role: .destructive) {
                    AvatarStore.delete(for: model.client.providerId)
                    WatchAvatar.Cache.delete(for: model.client.providerId)
                    avatarRevision += 1
                    pushToWatch()
                }
            }

            Button("Hide developer settings") { developerMode = false }
        } header: {
            Text("Developer")
        } footer: {
            Text("Sets the photo this app shows and sends to the watch. It changes nothing on the server - use Change Photo for that.")
        }
        .id(avatarRevision)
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
        AvatarStore.save(image, for: model.client.providerId)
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
        if model.snapshot == nil {
            return "No card loaded yet. Pull to refresh on the Check in tab."
        }
        return nil
    }

    private func performTransfer() {
        guard let snapshot = model.snapshot else { return }
        // Pins the card to this watch. Null when it has not checked in yet;
        // the first check-in after the transfer fills it in.
        model.transferToWatch(watchDeviceId: connectivity.lastWatchDeviceId)
        let creds = model.client.storedCredentialsJson() ?? ""
        connectivity.sendTransfer(snapshot: snapshot, credentialsJson: creds)
    }

    /// Signing out has to take the card off the watch too: the watch holds
    /// credentials of its own, and leaving a usable card on a wrist after the
    /// account has been signed out on the phone is the one thing the custody
    /// rules exist to prevent.
    private func signOut() async {
        connectivity.sendRevoke()
        model.reclaimToPhone()
        await model.signOut()
    }

    private func performRevoke() {
        model.revokeFromWatch()
        connectivity.sendRevoke()
    }

    private func performReclaim() {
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

    /// The installation id this device already knows without asking anyone: the
    /// binding it recorded, or failing that the one inside the card it is
    /// holding. Both survive a restart and neither needs a network.
    private var localInstallationId: String? {
        if let bound = model.client.readDeviceBinding().installationId { return bound }
        if let snapshot = model.snapshot {
            return model.client.credentialDeviceId(credential: snapshot.credential)
        }
        return nil
    }

    private func loadDeviceInfo() async {
        guard model.isSignedIn else { return }

        // Show what is known locally straight away. Offline, the three calls
        // below each sit out a 20-second timeout before failing, and there is
        // no reason to display "…" for a minute for a value already on disk.
        if currentInstallation == nil, let local = localInstallationId {
            currentInstallation = local
            installationIsLocal = true
        }

        if let result = try? await model.client.checkMatchingDevice(),
           let info = result.successOrNull as? DeviceRegistrationInfo {
            let active = info.hasActiveRegistrations
            let matching = info.isMatching
            deviceMatching = matching ? "Matching" : (active ? "Active, not matching" : "No registrations")
        } else {
            deviceMatching = unreachableLabel
        }

        if let result = try? await model.client.currentInstallation(),
           let info = result.successOrNull as? DeviceInstallationInfo,
           let installationId = info.installationId {
            currentInstallation = installationId
            installationIsLocal = false
        } else if let local = localInstallationId {
            // The server could not be asked, but the answer is not unknown.
            currentInstallation = local
            installationIsLocal = true
        } else {
            currentInstallation = unreachableLabel
            installationIsLocal = false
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
