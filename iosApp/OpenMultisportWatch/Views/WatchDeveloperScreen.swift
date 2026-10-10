import Shared
import SwiftUI

/// The developer's page, behind the phone's developer mode: what this watch
/// holds and whether the phone is in reach, and the watch's own request to
/// the server, with its answer. English only - it is a tool, not a screen.
struct WatchDeveloperScreen: View {
    @EnvironmentObject private var model: WatchCardModel

    var body: some View {
        List {
            Section("Server") {
                Button {
                    model.testServer()
                } label: {
                    Label("Test server connection", systemImage: "network")
                }
                if let test = model.serverTest {
                    Text(test)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Section("State") {
                fact("Card", model.isTransferred ? "on this watch" : "mirror of iPhone")
                fact("iPhone", model.isPhoneReachable ? "reachable" : "not reachable")
                fact("Lease valid", model.isLeaseValid ? "yes" : "no")
                fact("Lease until", model.leaseExpiresAt.map(Self.clock) ?? "none")
                fact("Elsewhere", model.isCardElsewhere ? "yes" : "no")
                fact("Revoked", model.isRevoked ? "yes" : "no")
                if let number = model.snapshot?.card.displayNumber {
                    fact("Card", number)
                }
                if let generated = model.snapshot?.generatedAtMillis {
                    fact("Snapshot", Self.clock(Date(timeIntervalSince1970: TimeInterval(generated) / 1000)))
                }
                fact("Next code", model.nextCodeRefreshAt.map(Self.clock) ?? "—")
            }
        }
        .navigationTitle("Developer")
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption)
        }
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
