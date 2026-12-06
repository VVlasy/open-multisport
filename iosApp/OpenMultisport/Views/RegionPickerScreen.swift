import Shared
import SwiftUI

/// Picks the provider region (country). Shown when a membership card is added, and
/// reachable again from Settings. The choice sets the API's country/language
/// path segments and the sign-in `country_code`, so it must match the account.
struct RegionPickerScreen: View {
    /// Called with the chosen country code (e.g. "cz").
    var onSelect: (String) -> Void
    /// Show a Cancel button (Settings) vs. a mandatory first-run pick.
    var showsCancel: Bool = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(CoreEnvironment.regions, id: \.code) { region in
                        Button {
                            // The owner moves on from here - to the sign-in,
                            // in the same cover. Dismissing as well closed the
                            // cover just as it turned into the sign-in.
                            onSelect(region.code)
                        } label: {
                            HStack(spacing: 12) {
                                Text(flag(for: region.code)).font(.title2)
                                Text(region.displayName)
                                Spacer()
                                if CoreEnvironment.region == region.code {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text("Region")
                } footer: {
                    Text("Choose the country your membership account belongs to. It sets the service region for sign-in and your card.")
                }
            }
            .navigationTitle("Select region")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showsCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }

    /// The flag emoji for a 2-letter ISO country code (regional indicators).
    private func flag(for code: String) -> String {
        let base: UInt32 = 0x1F1E6 - 0x41 // regional indicator 'A' minus ASCII 'A'
        var result = ""
        for scalar in code.uppercased().unicodeScalars where scalar.value >= 0x41 && scalar.value <= 0x5A {
            if let flagScalar = UnicodeScalar(base + scalar.value) {
                result.unicodeScalars.append(flagScalar)
            }
        }
        return result.isEmpty ? "🏳️" : result
    }
}
