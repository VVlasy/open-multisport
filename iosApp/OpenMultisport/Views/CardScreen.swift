import Shared
import SwiftUI

struct CardScreen: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @State private var previousBrightness: CGFloat?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let code = model.code, let snapshot = model.snapshot {
                        CheckInCodeView(code: code, maxHeight: 260)
                            .frame(maxWidth: .infinity)

                        CountdownLabel(code: code)

                        CardSummary(snapshot: snapshot)

                        if let usage = snapshot.usage {
                            UsageRow(usage: usage)
                        }
                    } else {
                        ContentUnavailableView(
                            "No card yet",
                            systemImage: "creditcard",
                            description: Text("Pull to refresh once you are signed in.")
                        )
                    }

                    StatusFooter(status: model.status, lastUpdated: model.lastUpdated)
                }
                .padding()
            }
            .navigationTitle("Check in")
            .refreshable { await model.load(forceRefresh: true) }
            .onAppear(perform: raiseBrightness)
            .onDisappear(perform: restoreBrightness)
        }
    }

    /// A dim screen is the most common reason a reader will not scan.
    private func raiseBrightness() {
        previousBrightness = UIScreen.main.brightness
        UIScreen.main.brightness = 1.0
    }

    private func restoreBrightness() {
        if let previousBrightness {
            UIScreen.main.brightness = previousBrightness
        }
    }
}

struct CountdownLabel: View {
    let code: RenderedCode

    var body: some View {
        if let remaining = code.secondsRemaining?.intValue {
            HStack(spacing: 6) {
                Image(systemName: code.isStale ? "exclamationmark.triangle" : "clock")
                Text(code.isStale ? "Expired - refresh to get a new code" : "New code in \(remaining)s")
            }
            .font(.footnote)
            .foregroundStyle(code.isStale ? .orange : .secondary)
        } else {
            Text("This code does not expire")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

struct CardSummary: View {
    let snapshot: CardSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                Text(name).font(.headline)
            }
            if let number = snapshot.card.displayNumber {
                Text(number).font(.system(.subheadline, design: .monospaced))
            }
            HStack(spacing: 8) {
                Text(snapshot.card.status.name.capitalized)
                    .font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(statusColor.opacity(0.18))
                    .foregroundStyle(statusColor)
                    .clipShape(Capsule())
                if let plan = snapshot.card.planName {
                    Text(plan).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusColor: Color {
        switch snapshot.card.status.name {
        case "ACTIVE": return .green
        case "SUSPENDED": return .orange
        case "EXPIRED": return .red
        default: return .secondary
        }
    }
}

struct UsageRow: View {
    let usage: UsageSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("This period").font(.subheadline.bold())
                Spacer()
                if let allowed = usage.visitsAllowed?.intValue {
                    Text("\(usage.visitsUsed) of \(allowed)")
                } else {
                    Text("\(usage.visitsUsed) visits")
                }
            }
            if let allowed = usage.visitsAllowed?.intValue, allowed > 0 {
                ProgressView(value: Double(usage.visitsUsed), total: Double(allowed))
            }
        }
        .font(.footnote)
        .padding()
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct StatusFooter: View {
    let status: CardModel.Status
    let lastUpdated: Date?

    var body: some View {
        VStack(spacing: 4) {
            switch status {
            case .offline(let message):
                Label(message, systemImage: "wifi.slash").foregroundStyle(.orange)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            case .loading:
                ProgressView()
            default:
                EmptyView()
            }
            if let lastUpdated {
                Text("Updated \(lastUpdated.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }
}
