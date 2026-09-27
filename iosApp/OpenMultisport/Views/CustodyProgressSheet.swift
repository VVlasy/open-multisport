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

    /// Runs when the user confirms, with the watch they chose - nil when there
    /// was nothing to choose - and returns whether the hand-off started, so
    /// the sheet does not report progress on one that was refused.
    ///
    /// The confirmation lives *inside* the sheet: an alert followed by a
    /// separate sheet meant two presentations stacked on one tap, when the
    /// whole thing is a single conversation - which watch, what will happen,
    /// go, watching it happen, done.
    let onConfirm: (_ watchId: String?) -> Bool

    @EnvironmentObject private var connectivity: PhoneConnectivity
    @Environment(\.dismiss) private var dismiss
    @State private var confirmed = false
    @State private var chosenWatchId: String?

    /// A choice only once the phone has heard from more than one watch. With
    /// one, the card goes to whichever watch is active, as it always did.
    private var needsWatchChoice: Bool {
        handoff == .toWatch && connectivity.knownWatches.count > 1
    }

    private var chosenWatch: KnownWatch? {
        guard let chosenWatchId else { return nil }
        return connectivity.knownWatches.first { $0.id == chosenWatchId }
    }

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
                Button("OK") { dismiss() }
                    .buttonStyle(.borderedProminent)
            } else if !confirmed, needsWatchChoice, chosenWatch == nil {
                watchChoice
            } else if !confirmed, let chosen = chosenWatch, !connectivity.isActiveWatch(chosen.id) {
                switchToWatch(chosen)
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
                Button(confirmAction) {
                    confirmed = onConfirm(chosenWatch?.id)
                }
                .buttonStyle(.borderedProminent)
                if chosenWatch != nil {
                    Button("Choose another watch") { chosenWatchId = nil }
                }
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
        .presentationDetents(needsWatchChoice ? [.medium, .large] : [.medium])
    }

    // MARK: - Which watch

    /// The step before the confirmation, when there is more than one watch.
    @ViewBuilder
    private var watchChoice: some View {
        TransferToWatchGlyph(size: 40)
            .foregroundStyle(Color.accentColor)
        Text("Which Apple Watch?").font(.headline)
        Text("This iPhone is paired with more than one Apple Watch. Choose the one that should hold the card.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        VStack(spacing: 8) {
            ForEach(connectivity.knownWatches, id: \.id) { watch in
                Button {
                    chosenWatchId = watch.id
                } label: {
                    HStack {
                        Image(systemName: "applewatch")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(watchName(watch)).foregroundStyle(.primary)
                            Text(watchDetail(watch))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .secondarySystemBackground)))
                }
                .buttonStyle(.plain)
            }
        }
        Button("Cancel") { dismiss() }
    }

    /// The chosen watch is not the one this iPhone is talking to.
    ///
    /// WatchConnectivity reaches only the active watch, and no app can switch
    /// it - so the wearer does, and this step waits. `activeWatchId` updates
    /// as soon as the switched-to watch is identified, which moves the sheet
    /// on to the confirmation by itself.
    @ViewBuilder
    private func switchToWatch(_ watch: KnownWatch) -> some View {
        Image(systemName: "applewatch.radiowaves.left.and.right")
            .font(.system(size: 40))
            .foregroundStyle(Color.accentColor)
        Text(L("Switch to \(watchName(watch))")).font(.headline)
        Text("This iPhone talks to one Apple Watch at a time. Put this watch on and open OpenMultisport on it — with Automatic Switch on, iPhone switches to it by itself. Or choose it in the Watch app on this iPhone, under All Watches.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        ProgressView()
        Button("Choose another watch") { chosenWatchId = nil }
        Button("Cancel") { dismiss() }
    }

    private func watchName(_ watch: KnownWatch) -> String {
        watch.name ?? L("Apple Watch")
    }

    private func watchDetail(_ watch: KnownWatch) -> String {
        if connectivity.isActiveWatch(watch.id) { return L("In use with this iPhone") }
        let seen = Date(timeIntervalSince1970: Double(watch.lastSeenMillis) / 1000)
        return L("Last seen \(seen.formatted(.relative(presentation: .named).locale(Localization.locale)))")
    }

    private var confirmTitle: String {
        switch handoff {
        case .toWatch:
            if let chosen = chosenWatch { return L("Transfer card to \(watchName(chosen))") }
            return L("Transfer card to Apple Watch")
        case .toPhone: return L("Return card to iPhone")
        }
    }

    private var confirmDetail: String {
        switch handoff {
        case .toWatch:
            return L("Your watch will show the code instead of this iPhone, and works on its own — no phone needed.\n\nIf the watch is disconnected for over 48 hours, you can revoke the card from here.")
        case .toPhone:
            return L("The card will return to this iPhone, and the watch will stop showing the code when it next connects.")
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
        case .toWatch: return connectivity.isTransferPending
        case .toPhone: return connectivity.isReclaimPending
        }
    }

    private var pendingTitle: String {
        switch handoff {
        case .toWatch: return L("Open the app on your Apple Watch")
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
            return L("Open OpenMultisport on your Apple Watch to finish. The watch stops showing the code as soon as it receives this — it will happen on its own the next time the watch wakes.")
        }
    }

    private var doneTitle: String {
        switch handoff {
        case .toWatch: return L("Card is on your Apple Watch")
        case .toPhone: return L("Card returned")
        }
    }

    private var doneDetail: String {
        switch handoff {
        case .toWatch: return L("Your watch has confirmed it holds the card, and can check you in on its own.")
        case .toPhone: return L("Your watch has confirmed it let go of the card.")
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
