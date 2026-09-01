import Shared
import SwiftUI

/// The whole point of the project: the check-in code, on the wrist, in one tap.
struct WatchCardScreen: View {
    @EnvironmentObject private var model: WatchCardModel

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if model.isRevoked {
                    revokedView
                } else if let code = model.code {
                    CheckInCodeView(code: code, maxHeight: 130)

                    if code.isStale {
                        Label("Expired", systemImage: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else if model.codeRefreshesEverySecond {
                        // A countdown that reads 1 every second is just noise.
                        Label("live", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if let remaining = code.secondsRemaining?.intValue {
                        Text("\(remaining)s")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if let usage = model.snapshot?.usage {
                        UsageCaption(usage: usage)
                    }

                    if model.isTransferred {
                        Label("Independent", systemImage: "checkmark.circle")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    } else if model.needsPhone {
                        Button("Refresh from iPhone", action: model.refresh)
                            .font(.caption2)
                    }
                } else {
                    noCardView
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Card")
    }

    private var revokedView: some View {
        VStack(spacing: 8) {
            Image(systemName: "xmark.circle")
                .font(.title2)
                .foregroundStyle(.red)
            Text("Card revoked")
                .font(.headline)
            Text("This card was revoked from your phone. Open the app on your iPhone to restore access.")
                .font(.caption2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 12)
    }

    private var noCardView: some View {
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
