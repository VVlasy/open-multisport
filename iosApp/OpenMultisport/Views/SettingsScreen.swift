import Shared
import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @State private var provider = CoreEnvironment.provider

    @State private var seedCardServiceId = ""
    @State private var seedInstallationId = ""
    @State private var seedCountryCode = "cz"
    @State private var seedWindId = "1"
    @State private var seedHolderName = ""
    @State private var seedDisplayNumber = ""
    @State private var seedSaved = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Provider") {
                    Picker("Backend", selection: $provider) {
                        ForEach(ProviderChoice.allCases, id: \.self) { choice in
                            Text(choice.displayName).tag(choice)
                        }
                    }
                    .onChange(of: provider) { _, newValue in
                        CoreEnvironment.provider = newValue
                    }
                    Text("Switching takes effect on next launch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    TextField("Card service id", text: $seedCardServiceId)
                        .keyboardType(.numberPad)
                    TextField("Installation id (GUID)", text: $seedInstallationId)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Country code", text: $seedCountryCode)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Country wind id", text: $seedWindId)
                        .keyboardType(.numberPad)
                    TextField("Holder name (optional)", text: $seedHolderName)
                    TextField("Card number (optional)", text: $seedDisplayNumber)
                    Button("Save card values") {
                        SeedCard(
                            cardServiceId: Int(seedCardServiceId) ?? 0,
                            installationId: seedInstallationId.trimmingCharacters(in: .whitespaces),
                            countryCode: seedCountryCode.trimmingCharacters(in: .whitespaces),
                            countryWindId: Int(seedWindId) ?? 1,
                            holderName: seedHolderName,
                            displayNumber: seedDisplayNumber
                        ).save()
                        seedSaved = true
                    }
                    if seedSaved {
                        Text("Saved. Choose “MultiSport (seeded)” above and relaunch.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("MultiSport card (personal, stays on this device)")
                } footer: {
                    Text("These build your real check-in code offline. The installation id must be the one your official app registered.")
                }

                Section("Apple Watch") {
                    LabeledContent("Watch app") {
                        Text(connectivity.isWatchAppInstalled ? "Installed" : "Not installed")
                    }
                    LabeledContent("Last synced") {
                        if let synced = connectivity.lastSyncedAt {
                            Text(synced, format: .dateTime.hour().minute().second())
                        } else {
                            Text("Never")
                        }
                    }
                    Button("Sync now") {
                        if let snapshot = model.snapshot {
                            connectivity.send(snapshot)
                        }
                    }
                    .disabled(model.snapshot == nil)
                }

                Section {
                    Button("Sign out", role: .destructive) {
                        Task { await model.signOut() }
                    }
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                let s = SeedCard.current
                if s.cardServiceId > 0 { seedCardServiceId = String(s.cardServiceId) }
                if !s.installationId.isEmpty { seedInstallationId = s.installationId }
                seedCountryCode = s.countryCode
                seedWindId = String(s.countryWindId)
                seedHolderName = s.holderName
                seedDisplayNumber = s.displayNumber
            }
        }
    }
}
