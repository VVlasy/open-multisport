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

    /// Runs when the user confirms. The confirmation lives *inside* the sheet:
    /// an alert followed by a separate sheet meant two presentations stacked on
    /// one tap, when the whole thing is a single conversation - what will
    /// happen, go, watching it happen, done.
    let onConfirm: () -> Void

    /// For a hand-off to a watch: runs with the chosen target instead of
    /// `onConfirm`.
    var onTransfer: ((TransferTarget) -> Void)? = nil
    /// For a return: called off before the watch answered.
    var onCancelReturn: (() -> Void)? = nil
    /// For a return that the watch is not answering: the card taken back by force.
    var onForceRemove: (() -> Void)? = nil
    /// For a watch the app is gone from: the id taken back from the server
    /// instead. Answers whether it worked.
    var onRestoreFromServer: (() async -> Bool)? = nil
    @State private var restoring = false
    @State private var restoreFailed = false

    @EnvironmentObject private var connectivity: PhoneConnectivity
    @ObservedObject private var garmin = GarminConnectivity.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmed = false
    /// The watch taken, once a glyph has been tapped and it can take the card.
    @State private var chosen: TransferTarget?
    /// Why the kind just tapped cannot take the card, shown in place of the glyphs.
    @State private var kindBlock: TransferBlock?
    /// Garmin was tapped with no watch of its own to offer: Garmin Connect's
    /// picker is up, or a watch's app status is being asked for, and the
    /// sheet carries on by itself when an answer arrives.
    @State private var awaitingGarmin = false
    /// Since when the sheet has been waiting - for Garmin Connect's picker,
    /// or for the Garmin to confirm - and whether that has gone on too long.
    @State private var waitStartedAt: Date?
    @State private var waitedTooLong = false
    private let waitTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// Several Garmins have the app: which one.
    @State private var pickingGarmin = false

    private var target: TransferTarget? { chosen }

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
            } else if handoff == .toWatch, let kindBlock {
                // The kind just tapped cannot take the card: say why, and the
                // way back to the glyphs - or, for a Garmin, the way to one.
                Image(systemName: kindBlock.symbol)
                    .font(.system(size: 40))
                    .foregroundStyle(kindBlock.tint)
                Text(kindBlock.title).font(.headline)
                Text(kindBlock.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if kindBlock.opensSettings {
                    // iOS asks for Bluetooth once; after a refusal, or with
                    // it switched off, the way back is the Settings app.
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        Label("Open Settings", systemImage: "gear")
                    }
                    .buttonStyle(.bordered)
                } else if kindBlock.isGarmin {
                    if kindBlock.opensStore {
                        // The app is not on the watch: the store, then back
                        // here once it is.
                        Button {
                            UIApplication.shared.open(GarminConnectivity.storeURL)
                        } label: {
                            Label("Install from the Connect IQ store", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button {
                        self.kindBlock = nil
                        awaitingGarmin = true
                        garmin.chooseDevices()
                    } label: {
                        Label("Choose a Garmin in Garmin Connect", systemImage: "applewatch.radiowaves.left.and.right")
                    }
                    .buttonStyle(.bordered)
                }
                Button("Back") { self.kindBlock = nil }
                    .buttonStyle(.borderedProminent)
            } else if handoff == .toWatch, chosen == nil {
                Image(systemName: "applewatch.and.arrow.forward")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("Which watch?").font(.headline)
                Text("Only one watch holds the card at a time.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Divider()
                if pickingGarmin {
                    // Several Garmins with the app: by name.
                    ForEach(garmin.devices.filter(\.appInstalled)) { device in
                        Button(device.name) { chosen = .garmin(device) }
                            .buttonStyle(.bordered)
                    }
                    Button("Back") { pickingGarmin = false }
                } else {
                    // The same two glyphs as the Card tab's first card, side by
                    // side and split by a line: the glyphs are the buttons. Each
                    // answers for its kind when tapped.
                    HStack(spacing: 0) {
                        kindButton(.garmin, title: garminTitle) { chooseGarmin() }
                        Divider().frame(height: 76)
                        kindButton(.apple, title: WatchChoice.apple.title) { chooseApple() }
                    }
                    if awaitingGarmin {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(garmin.devices.isEmpty ? L("Waiting for Garmin Connect…") : L("Checking your Garmin…"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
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
                    Text("Open the Open Multisport app on \(device.name) to receive the card. The watch then works for 48 hours without this iPhone and needs it nearby to confirm the card after that.")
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
                Button("Cancel") { dismiss() }
            } else if isPending {
                if case .garmin? = target, let failure = garmin.transferFailure {
                    // The hand-off could not even be sent. Garmin Connect
                    // said why, in short; the way forward is to try again.
                    Image(systemName: "applewatch.slash")
                        .font(.system(size: 40))
                        .foregroundStyle(.orange)
                    Text("Not sent yet").font(.headline)
                    Text(failure)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Try again") {
                        if let onTransfer, let target { onTransfer(target) }
                    }
                    .buttonStyle(.bordered)
                } else {
                    ProgressView()
                        .controlSize(.large)
                    Text(pendingTitle).font(.headline)
                    Text(pendingDetail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if waitedTooLong, handoff == .toWatch, case .garmin? = target {
                        // Half a minute without the watch's word: the one
                        // thing that usually mends it is said again, with
                        // the hand-off sent once more.
                        Text("Still waiting. The Open Multisport app must be open on the watch to receive the card.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                        Button("Send again") {
                            waitStartedAt = nil
                            waitedTooLong = false
                            if let onTransfer, let target { onTransfer(target) }
                        }
                        .buttonStyle(.bordered)
                    }
                    if handoff == .toPhone, holderAppGone {
                        // The watch's app is gone - Garmin Connect's definite
                        // word, or watchOS's - so the card can never come
                        // back through it. The server still registers the
                        // id, and that is where it is taken back from; the
                        // forced removal only once the registration has
                        // moved on.
                        Text("Open Multisport is no longer on the watch. Restore the card from the server instead.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                        if restoreFailed {
                            Text("The card couldn't be restored from the server. Force remove it from the watch instead.")
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                            Button("Force remove from watch", role: .destructive) {
                                onForceRemove?()
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button {
                                restoring = true
                                Task {
                                    let ok = await onRestoreFromServer?() ?? false
                                    restoring = false
                                    if ok { dismiss() } else { restoreFailed = true }
                                }
                            } label: {
                                if restoring {
                                    ProgressView()
                                } else {
                                    Label("Restore from server", systemImage: "icloud.and.arrow.down")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(restoring)
                        }
                    } else if waitedTooLong, handoff == .toPhone {
                        // Half a minute without the watch letting go: the way
                        // out for a watch that is lost or cannot be reached,
                        // with what it costs said plainly.
                        Text("Still waiting. If the watch is lost or can't be reached, you can remove the card by force. You will need to sign in again and verify your photo.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                        Button("Force remove from watch", role: .destructive) {
                            onForceRemove?()
                            dismiss()
                        }
                        .buttonStyle(.bordered)
                    }
                }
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
                if handoff == .toPhone, isPending {
                    // Not to be closed on: the watch has not let go, and a
                    // sheet that goes away leaves the two screens disagreeing
                    // about where the card is. The way out is to call the
                    // return off; the card stays on the watch.
                    Button("Cancel return") {
                        onCancelReturn?()
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button(isPending ? L("Close") : L("Done")) { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .presentationDetents([.medium])
        .interactiveDismissDisabled(handoff == .toPhone && confirmed && isPending)
        // The waits have an end: twenty seconds for Garmin Connect's picker
        // to come back, half a minute for the watch to confirm.
        .onReceive(waitTimer) { now in
            let pendingGarmin: Bool = {
                if case .garmin? = target { return isPending && garmin.transferFailure == nil }
                return false
            }()
            let pendingReturn = handoff == .toPhone && confirmed && isPending
            guard awaitingGarmin || pendingGarmin || pendingReturn else {
                waitStartedAt = nil
                waitedTooLong = false
                return
            }
            guard let since = waitStartedAt else {
                waitStartedAt = now
                return
            }
            if awaitingGarmin, now.timeIntervalSince(since) > 20 {
                awaitingGarmin = false
                waitStartedAt = nil
                kindBlock = TransferBlock(
                    title: L("No answer from Garmin Connect"),
                    detail: L("Garmin Connect didn't hand a watch back. Open it once, check that your watch is connected there, and try again."),
                    symbol: "applewatch.slash",
                    tint: .orange,
                    isGarmin: true
                )
            } else if pendingGarmin || pendingReturn, now.timeIntervalSince(since) > 30 {
                waitedTooLong = true
            }
        }
        .onAppear {
            // Opened on the way back from Garmin Connect's picker: the
            // watch's app status is still being asked for.
            if handoff == .toWatch, garmin.probing > 0, !garmin.hasWatchWithApp { awaitingGarmin = true }
        }
        .onReceive(garmin.$devices) { _ in advanceIfGarminAnswered() }
        .onReceive(garmin.$probing) { _ in advanceIfGarminAnswered() }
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

    /// One of the two glyphs: the kind's symbol over its name.
    private func kindButton(_ kind: WatchChoice, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                kind.mark
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.accentColor)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    /// "Garmin", or the one Garmin with the app by its name.
    /// Whether the watch holding the card has lost the app, by a definite
    /// answer: Garmin Connect's for a Garmin, watchOS's for the Apple Watch.
    private var holderAppGone: Bool {
        if garmin.isReclaimPending { return garmin.holderAppMissing }
        if connectivity.isReclaimPending { return !connectivity.isWatchAppInstalled }
        return false
    }

    private var garminTitle: String {
        let installed = garmin.devices.filter(\.appInstalled)
        return installed.count == 1 ? installed[0].name : WatchChoice.garmin.title
    }

    private func chooseApple() {
        if let block = TransferBlock.apple(connectivity: connectivity) {
            kindBlock = block
        } else {
            chosen = .apple
        }
    }

    /// A Garmin with the app takes the card; several ask which; none known
    /// opens Garmin Connect's picker and waits; a watch still being asked
    /// about waits; a watch without the app is said so.
    private func chooseGarmin() {
        let installed = garmin.devices.filter(\.appInstalled)
        // A Garmin chosen at an earlier hand-off is taken straight. After the
        // card came back the choice is forgotten, and Garmin Connect is
        // asked again - even though it will name the same watch - so the
        // member sees the Garmin chosen afresh.
        let confirmed = WatchChoice.current == .garmin
        if installed.count == 1, confirmed {
            chosen = .garmin(installed[0])
        } else if installed.count > 1, confirmed {
            pickingGarmin = true
        } else if garmin.devices.isEmpty || !garmin.isReady || !confirmed {
            awaitingGarmin = true
            garmin.chooseDevices()
        } else if garmin.probing > 0 {
            awaitingGarmin = true
        } else {
            kindBlock = TransferBlock.garmin(garmin)
        }
    }

    /// Garmin Connect answered, or a watch's app status did: carry on to the
    /// confirmation, or say why not.
    private func advanceIfGarminAnswered() {
        guard awaitingGarmin, chosen == nil else { return }
        let installed = garmin.devices.filter(\.appInstalled)
        if installed.count == 1 {
            awaitingGarmin = false
            chosen = .garmin(installed[0])
        } else if installed.count > 1 {
            awaitingGarmin = false
            pickingGarmin = true
        } else if !garmin.devices.isEmpty, garmin.probing == 0 {
            awaitingGarmin = false
            kindBlock = TransferBlock.garmin(garmin)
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
            return L("Your watch will show the code instead of this iPhone, and works on its own — no phone needed.\n\nThe watch keeps working for 48 hours without this iPhone or the internet, then needs one of them to confirm the card is still yours.")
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
        case .toPhone:
            // The one thing that finishes it, as the title: the app on the
            // watch, by the watch's name.
            return garmin.isReclaimPending ? L("Open Open Multisport on your Garmin") : L("Open Open Multisport on your Apple Watch")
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
            return L("The return finishes the moment the app is open on the watch and the watch is near this iPhone. Nothing else is needed.")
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

    var kind: WatchChoice {
        switch self {
        case .apple: return .apple
        case .garmin: return .garmin
        }
    }
}
