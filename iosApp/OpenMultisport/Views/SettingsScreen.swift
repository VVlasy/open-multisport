import Shared
import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @State private var provider = CoreEnvironment.provider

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
        }
    }
}
