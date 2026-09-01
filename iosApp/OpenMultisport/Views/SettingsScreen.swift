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

                Section("Device Registration") {
                    LabeledContent("Device matching") {
                        Text(deviceMatching ?? "…")
                    }
                    LabeledContent("Installation ID") {
                        Text(currentInstallation ?? "…")
                            .font(.system(.caption2, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    LabeledContent("SMS via email") {
                        Text(smsViaEmail ?? "…")
                    }
                }

                Section {
                    Button("Sign out", role: .destructive) {
                        Task { await model.signOut() }
                    }
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
            .task { await loadConsents() }
            .task { await loadDeviceInfo() }
            .confirmationDialog(
                "Transfer card to Apple Watch",
                isPresented: $showTransferConfirm,
                titleVisibility: .visible
            ) {
                Button("Transfer to Watch", role: .destructive) { performTransfer() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("After transfer, the QR code will only appear on your phone when the watch is connected. Your watch will work independently and can show the code without the phone.\n\nIf you lose connection for over 48 hours, you can revoke the card from the watch remotely.")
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
            LabeledContent("Watch reachable") {
                Text(connectivity.isWatchReachable ? "Yes" : "No")
                    .foregroundStyle(connectivity.isWatchReachable ? .green : .secondary)
            }

            switch model.cardLocation {
            case .phone:
                LabeledContent("Card location") {
                    Label("Phone", systemImage: "iphone")
                }
                Button {
                    showTransferConfirm = true
                } label: {
                    Label("Transfer card to Watch", systemImage: "applewatch.radiowaves.left.and.right")
                }
                .disabled(model.snapshot == nil || !connectivity.isWatchAppInstalled)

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

                if connectivity.isWatchReachable {
                    Button {
                        showReclaimConfirm = true
                    } label: {
                        Label("Return card to phone", systemImage: "iphone")
                    }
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

    private func performTransfer() {
        guard let snapshot = model.snapshot else { return }
        model.transferToWatch()
        let creds = model.client.storedCredentialsJson() ?? ""
        connectivity.sendTransfer(snapshot: snapshot, credentialsJson: creds)
    }

    private func performRevoke() {
        model.revokeFromWatch()
        connectivity.sendRevoke()
    }

    private func performReclaim() {
        model.reclaimToPhone()
        connectivity.sendRevoke()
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

    private func loadDeviceInfo() async {
        guard model.isSignedIn else { return }

        if let result = try? await model.client.checkMatchingDevice(),
           let info = result.successOrNull as? DeviceRegistrationInfo {
            let active = info.hasActiveRegistrations
            let matching = info.isMatching
            deviceMatching = matching ? "Matching" : (active ? "Active, not matching" : "No registrations")
        } else {
            deviceMatching = "Unavailable"
        }

        if let result = try? await model.client.currentInstallation(),
           let info = result.successOrNull as? DeviceInstallationInfo {
            currentInstallation = info.installationId ?? "None"
        } else {
            currentInstallation = "Unavailable"
        }

        if let result = try? await model.client.isSmsViaEmailAllowed(),
           let allowed = result.successOrNull {
            smsViaEmail = allowed.boolValue ? "Allowed" : "Not allowed"
        } else {
            smsViaEmail = "Unavailable"
        }
    }
}
