import Shared
import SwiftUI

/// The whole point of the project: the check-in code, on the wrist, in one tap.
struct WatchCardScreen: View {
    @EnvironmentObject private var model: WatchCardModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let code = model.code {
                    CheckInCodeView(code: code, maxHeight: 130)

                    if code.isStale {
                        Label("Expired", systemImage: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else if let remaining = code.secondsRemaining?.intValue {
                        Text("\(remaining)s")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if let usage = model.snapshot?.usage {
                        UsageCaption(usage: usage)
                    }

                    if model.needsPhone {
                        Button("Refresh from iPhone", action: model.refresh)
                            .font(.caption2)
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .font(.title2)
                        Text("Open the app on your iPhone to send your card here.")
                            .font(.caption2)
                            .multilineTextAlignment(.center)
                        Button("Try again", action: model.refresh)
                            .font(.caption2)
                    }
                    .padding(.top, 12)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Card")
    }
}

struct UsageCaption: View {
    let usage: UsageSummary

    var body: some View {
        if let remaining = usage.visitsRemaining?.intValue {
            Text("\(remaining) left this period")
                .font(.caption2)
                .foregroundStyle(.secondary)
        } else {
            Text("\(usage.visitsUsed) visits")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
