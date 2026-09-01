import Shared
import SwiftUI

/// The whole point of the project: the check-in code, on the wrist, in one tap.
struct WatchCardScreen: View {
    @EnvironmentObject private var model: WatchCardModel

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if model.isRevoked, !model.isRevokeAcknowledged {
                    revokedView
                } else if model.code != nil, !model.canShowCode {
                    mirrorView
                } else if let code = model.code {
                    CheckInCodeView(code: code, maxHeight: 130)

                    // One quiet line, not a stack of badges. At a turnstile the
                    // code is the only thing that matters; everything else is
                    // there to be glanced at, not read.
                    statusLine(for: code)

                    // Who the card belongs to, for the person checking it.
                    profile

                    if let usage = model.snapshot?.usage {
                        UsageCaption(usage: usage)
                    }

                    if !model.isTransferred, model.needsPhone {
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

    @ViewBuilder
    private func statusLine(for code: RenderedCode) -> some View {
        if code.isStale {
            Label("Expired", systemImage: "exclamationmark.triangle")
                .font(.caption2)
                .foregroundStyle(.orange)
        } else if model.isLiveCode {
            // A countdown that reads 1 every second is just noise.
            Text("live")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        } else if let remaining = code.secondsRemaining?.intValue {
            Text("\(remaining)s")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    private var profile: some View {
        VStack(spacing: 5) {
            Group {
                if let avatar = model.avatar {
                    Image(uiImage: avatar)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 62, height: 62)
            .clipShape(Circle())

            if let name = model.holderName {
                Text(name)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            if let number = model.snapshot?.card.displayNumber {
                Text(number)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if let warning = model.photoWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
        }
        .padding(.top, 6)
    }

    /// The card is on the phone and the phone is not here.
    ///
    /// Yellow, not red: nothing is wrong and nothing has been taken away - the
    /// watch is a mirror in this mode, and a mirror needs the thing it reflects.
    private var mirrorView: some View {
        VStack(spacing: 8) {
            Image(systemName: "iphone.gen3")
                .font(.title2)
                .foregroundStyle(.yellow)
            Text("Card transferred to iPhone")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Only available when your phone is nearby. Transfer the card to this watch to use it on its own.")
                .font(.caption2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Try again", action: model.refresh)
                .font(.caption2)
        }
        .padding(.top, 12)
    }

    private var revokedView: some View {
        VStack(spacing: 8) {
            Image(systemName: "xmark.circle")
                .font(.title2)
                .foregroundStyle(.red)
            Text("Card removed")
                .font(.headline)
            Text("This card is no longer active on this watch — it was returned to your phone, or activated on another device. Open the app on your iPhone to restore access.")
                .font(.caption2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("OK", action: model.acknowledgeRevoke)
                .font(.caption2)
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
