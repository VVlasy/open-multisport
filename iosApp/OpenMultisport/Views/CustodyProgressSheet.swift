import SwiftUI

/// Waits for the watch to acknowledge a hand-off, in either direction.
///
/// Both rides are `transferUserInfo`: guaranteed, but not immediate - they land
/// when the watch next wakes. Without this the buttons would look like they had
/// done something instant, and there would be no way to tell whether the watch
/// had actually taken the card or let go of it.
struct CustodyProgressSheet: View {

    enum Handoff { case toWatch, toPhone }

    let handoff: Handoff

    /// Set when the hand-off cannot start. The sheet then explains instead of
    /// offering, which is the point: a disabled button with the reason hidden
    /// somewhere else left "Transfer to Apple Watch" looking broken to anyone
    /// without a watch, rather than answered.
    var blocked: TransferBlock?

    /// The watches a hand-off can go to. With more than one kind in reach -
    /// an Apple Watch and a Garmin, say - the sheet asks which first; with
    /// exactly one it goes straight to the confirmation.
    var targets: [TransferTarget] = []

    /// Runs when the user confirms. The confirmation lives *inside* the sheet:
    /// an alert followed by a separate sheet meant two presentations stacked on
    /// one tap, when the whole thing is a single conversation - what will
    /// happen, go, watching it happen, done.
    let onConfirm: () -> Void

    /// For a hand-off to a watch: runs with the chosen target instead of
    /// `onConfirm`.
    var onTransfer: ((TransferTarget) -> Void)? = nil

    @EnvironmentObject private var connectivity: PhoneConnectivity
    @ObservedObject private var garmin = GarminConnectivity.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmed = false
    @State private var chosen: TransferTarget?

    private var target: TransferTarget? { chosen ?? (targets.count == 1 ? targets.first : nil) }

    var body: some View {
        VStack(spacing: 16) {
            if let blocked {
                Image(systemName: blocked.symbol)
                    .font(.system(size: 40))
                    .foregroundStyle(blocked.tint)
                Text(blocked.title).font(.headline)
                Text(blocked.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                garminPicker
                Button("OK") { dismiss() }
                    .buttonStyle(.borderedProminent)
            } else if handoff == .toWatch, target == nil, targets.count > 1 {
                Image(systemName: "applewatch.and.arrow.forward")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("Which watch?").font(.headline)
                Text("More than one watch can take the card. Only one holds it at a time.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                // The same two glyphs as the Card tab's first card, side by
                // side and split by a line: the glyphs are the buttons.
                Divider()
                HStack(spacing: 0) {
                    ForEach(Array(targets.enumerated()), id: \.offset) { index, candidate in
                        if index > 0 { Divider().frame(height: 76) }
                        Button {
                            chosen = candidate
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: candidate.kind.systemImage)
                                    .font(.system(size: 42))
                                Text(candidate.title)
                                    .font(.subheadline.weight(.semibold))
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                    }
                }
                Button("Cancel") { dismiss() }
            } else if !confirmed {
                Group {
                    if handoff == .toWatch {
                        TransferToWatchGlyph(size: 40)
                    } else {
                        Image(systemName: "iphone")
                            .font(.system(size: 40))
                    }
                }
                .foregroundStyle(Color.accentColor)
                Text(confirmTitle).font(.headline)
                Text(confirmDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if case .garmin(let device)? = target {
                    Text("Going to \(device.name) through Garmin Connect. Open the Open Multisport app on the watch to receive it; the watch keeps working for 48 hours without this iPhone, then needs this iPhone nearby to confirm the card.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button(confirmAction) {
                    confirmed = true
                    if handoff == .toWatch, let onTransfer, let target {
                        onTransfer(target)
                    } else {
                        onConfirm()
                    }
                }
                .buttonStyle(.borderedProminent)
                garminPicker
                Button("Cancel") { dismiss() }
            } else if isPending {
                ProgressView()
                    .controlSize(.large)
                Text(pendingTitle).font(.headline)
                Text(pendingDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.green)
                Text(doneTitle).font(.headline)
                Text(doneDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            // Only once underway: the confirm page has its own pair of
            // buttons, and a third one saying "Done" on a step that has not
            // started is an invitation to dismiss the wrong thing.
            if confirmed {
                Button(isPending ? L("Close") : L("Done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .presentationDetents([.medium])
        // Closed with the hand-off still unconfirmed: it is withdrawn. A
        // sheet that goes away leaving a hand-off queued hands the card to a
        // watch nobody is looking at.
        .onDisappear {
            guard handoff == .toWatch, confirmed, isPending else { return }
            if case .garmin? = target {
                garmin.cancelTransfer()
            } else {
                connectivity.cancelTransfer()
            }
        }
    }

    /// The way to a Garmin that is not on offer yet. iOS has no device list:
    /// a Garmin is known only once Garmin Connect Mobile's picker has named
    /// it, so the picker is reachable from here, where the watch is missed,
    /// and not only from Settings.
    @ViewBuilder
    private var garminPicker: some View {
        if handoff == .toWatch, garmin.isConnectMobileInstalled || !garmin.isReady, !garmin.hasWatchWithApp {
            Button {
                garmin.chooseDevices()
            } label: {
                Label("Choose a Garmin in Garmin Connect", systemImage: "applewatch.radiowaves.left.and.right")
            }
            .buttonStyle(.bordered)
            Text("Garmin Connect opens with the watches it is paired with. Pick yours with the Open Multisport app installed and come back here.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var confirmTitle: String {
        switch handoff {
        case .toWatch:
            // Named once a target is known; "your watch" while the sheet is
            // still asking which, or has none to offer.
            if case .garmin? = target { return L("Transfer card to your Garmin") }
            if case .apple? = target { return L("Transfer card to Apple Watch") }
            return L("Transfer card to your watch")
        case .toPhone: return L("Return card to iPhone")
        }
    }

    private var confirmDetail: String {
        switch handoff {
        case .toWatch:
            return L("Your watch will show the code instead of this iPhone, and works on its own — no phone needed. The card's device id moves to the watch; this iPhone keeps only a fingerprint of it.\n\nThe watch keeps working for 48 hours without this iPhone or the internet, then needs one of them to confirm the card is still yours. If the watch is disconnected for over 48 hours, you can revoke the card from here.")
        case .toPhone:
            return L("The card will return to this iPhone. The watch stops showing the code when it next connects and hands the card's device id back; the code appears here once it has.")
        }
    }

    private var confirmAction: String {
        switch handoff {
        case .toWatch: return L("Transfer to Watch")
        case .toPhone: return L("Return to iPhone")
        }
    }

    private var isPending: Bool {
        switch handoff {
        case .toWatch: return connectivity.isTransferPending || garmin.isTransferPending
        // Custody back is half the return; the id is the other half, and the
        // sheet is not done until the code can actually be drawn here.
        case .toPhone: return connectivity.isReclaimPending || connectivity.isReturnPending || garmin.isReclaimPending
        }
    }

    private var pendingTitle: String {
        switch handoff {
        case .toWatch:
            if case .garmin? = target { return L("Open Open Multisport on your Garmin") }
            return L("Open the app on your Apple Watch")
        case .toPhone: return L("Returning your card")
        }
    }

    private var pendingDetail: String {
        switch handoff {
        case .toWatch:
            // The instruction leads, because the button can be pressed with the
            // watch asleep on a shelf: this sheet is the step that tells you
            // what makes it finish.
            return L("The card is handed over the moment your watch receives it. Until it confirms, the card stays right here on this iPhone — you can close this and it will finish on its own next time the watch wakes.")
        case .toPhone:
            // Whichever watch holds it: custody has already flipped here, so
            // the holder's kind is not something this sheet can still read.
            return L("Open the Open Multisport app on your watch to finish. The watch stops showing the code as soon as it receives this and hands the card's device id back — it happens on its own the next time the watch wakes.")
        }
    }

    private var doneTitle: String {
        switch handoff {
        case .toWatch:
            if case .garmin? = target { return L("Card is on your Garmin") }
            return L("Card is on your Apple Watch")
        case .toPhone: return L("Card returned")
        }
    }

    private var doneDetail: String {
        switch handoff {
        case .toWatch: return L("Your watch has confirmed it holds the card, and can check you in on its own.")
        case .toPhone: return L("Your watch has confirmed it let go of the card and handed its device id back.")
        }
    }
}

/// An Apple Watch with a small arrow badge tucked into its lower-leading
/// corner - the way Apple's own badged symbols are drawn, composed by hand
/// because no shipped SF Symbol has this combination. The badge gets a
/// background-coloured knockout ring so it reads as a badge sitting on the
/// glyph rather than two shapes colliding.
struct TransferToWatchGlyph: View {
    /// The watch glyph's point size; the badge and offsets scale from it.
    var size: CGFloat

    var body: some View {
        Image(systemName: "applewatch")
            .font(.system(size: size))
            .overlay(alignment: .bottomLeading) {
                Image(systemName: "arrow.forward.circle.fill")
                    .font(.system(size: size * 0.55, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .background(Circle().fill(.background).padding(-size * 0.06))
                    .offset(x: -size * 0.24, y: size * 0.12)
            }
    }
}

/// Where a hand-off goes: the Apple Watch over WatchConnectivity, or one
/// Garmin over Garmin Connect Mobile.
enum TransferTarget {
    case apple
    case garmin(GarminConnectivity.GarminDevice)

    var title: String {
        switch self {
        case .apple: return L("Apple Watch")
        case .garmin(let device): return device.name
        }
    }

    /// The hand-offs on offer: the Apple Watch when it has the app, and every
    /// Garmin that does. More than one and the sheet asks; the one taken
    /// becomes the member's choice of watch.
    @MainActor
    static func available(connectivity: PhoneConnectivity) -> [TransferTarget] {
        var targets: [TransferTarget] = []
        if connectivity.isWatchAppInstalled { targets.append(.apple) }
        for device in GarminConnectivity.shared.devices where device.appInstalled {
            targets.append(.garmin(device))
        }
        return targets
    }

    var kind: WatchChoice {
        switch self {
        case .apple: return .apple
        case .garmin: return .garmin
        }
    }
}
