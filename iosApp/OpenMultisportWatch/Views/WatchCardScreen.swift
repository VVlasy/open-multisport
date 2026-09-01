import Shared
import SwiftUI
import WatchKit

/// The whole point of the project: the check-in code, on the wrist, in one tap.
struct WatchCardScreen: View {
    @EnvironmentObject private var model: WatchCardModel

    /// Anchors for the two things worth jumping between.
    private enum Anchor: Hashable { case code, profile }

    // No NavigationStack. It reserves a navigation-bar row *on top of* the
    // clock's safe area, and that row was the margin above the code - the top
    // bar cannot hold the link for free after all. The link lives at the foot
    // of the content instead, where it costs nothing above the fold and doubles
    // as the hint that there is more below the code.
    var body: some View {
        ScrollViewReader { proxy in
            scrollingCard
                // Tap the upper two thirds of the screen for the code, the
                // lower third for the photo. A crown-scroll on a wrist is
                // fiddly when someone is waiting at a desk; a tap is not.
                //
                // `simultaneousGesture` so the buttons underneath still work,
                // and a spatial tap because the zone depends on where the
                // finger landed on the *screen*, not in the scrolled content.
                .simultaneousGesture(
                    SpatialTapGesture(coordinateSpace: .global).onEnded { event in
                        let screenHeight = WKInterfaceDevice.current().screenBounds.height
                        let wantsCode = event.location.y < screenHeight * 2 / 3
                        withAnimation {
                            proxy.scrollTo(
                                wantsCode ? Anchor.code : Anchor.profile,
                                anchor: wantsCode ? .top : .bottom
                            )
                        }
                    }
                )
        }
    }

    private var scrollingCard: some View {
        ScrollView {
            VStack(spacing: 10) {
                if model.isRevoked, !model.isRevokeAcknowledged {
                    revokedView
                } else if model.code != nil, !model.canShowCode {
                    mirrorView
                } else if model.code != nil, model.isConfirmingPhone {
                    checkingView
                } else if let code = model.code {
                    // As large as the screen will take. The code is the
                    // reason the app exists, and module size is what decides
                    // whether a reader locks on at arm's length.
                    CheckInCodeView(code: code, maxHeight: 155)
                        .id(Anchor.code)

                    // One quiet line, not a stack of badges. At a turnstile the
                    // code is the only thing that matters; everything else is
                    // there to be glanced at, not read.
                    statusLine(for: code)

                    // Who the card belongs to, for the person checking it.
                    profile
                        .id(Anchor.profile)

                    if let usage = model.snapshot?.usage {
                        UsageCaption(usage: usage)
                    }

                    // Always present, so it can never shift anything by
                    // appearing, and last so it never competes with the code.
                    refreshLink

                } else {
                    noCardView
                }
            }
            .padding(.horizontal, 2)
        }
        // watchOS reserves a strip at the top for the clock. Taking it back is
        // the only way to start the code any higher, and it is the code's own
        // white quiet zone that ends up under the time, not any modules.
        .ignoresSafeArea(edges: .top)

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

    /// A transferred watch refreshes from the API on its own; a mirroring one
    /// asks the phone. Same button either way - `model.refresh` picks.
    private var refreshLink: some View {
        Button(action: model.refresh) {
            Text("Refresh")
                .font(.system(size: 13))
                .foregroundStyle(.blue)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
    }

    /// Shown while the watch is still deciding whether the phone is around.
    /// Sized to the code it stands in for, so settling either way moves nothing.
    private var checkingView: some View {
        VStack(spacing: 8) {
            ProgressView()
            Text("Looking for your phone")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 155)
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
