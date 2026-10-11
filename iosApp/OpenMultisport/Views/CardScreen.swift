import PhotosUI
import Shared
import SwiftUI

struct CardScreen: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @State private var previousBrightness: CGFloat?
    @State private var showTransferSheet = false
    @State private var showReclaimSheet = false
    @State private var showElsewhereSheet = false
    /// So the sheet announces itself once per arrival at the state, not on
    /// every return to this tab.
    @State private var showCardSetup = false
    @State private var showPhotoChange = false
    @State private var rejectedAvatarItem: PhotosPickerItem?
    @AppStorage("cardFullBrightness") private var cardFullBrightness = true
    /// Observed here so the selection card leaves the moment a choice is made.
    @ObservedObject private var garmin = GarminConnectivity.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // In the content rather than the navigation bar: the bar
                    // can only render a title small and centred, and this is a
                    // masthead - large, left, and happy to scroll away.
                    HStack(spacing: 10) {
                        Image("AppMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Text("OpenMultisport")
                            .font(.largeTitle.bold())
                        Spacer()
                    }

                    if model.isCardOnWatch, !model.needsCardSetup {
                        cardOnWatchView
                    } else if let snapshot = model.snapshot,
                              model.code != nil || model.needsCardSetup {
                        // Second from the top by design: the hand-off is a
                        // navigation-level act, not a detail of the code below.
                        if showsCardDetails {
                            HStack {
                                Spacer()
                                Button {
                                    showTransferSheet = true
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("Transfer to watch")
                                        TransferToWatchGlyph(size: 14)
                                    }
                                    .font(.footnote)
                                }
                                // Always live, and shown even with no watch
                                // paired. Every reason it cannot happen - no
                                // watch, no watch app, no card here - is one the
                                // sheet can state, and a link that is hidden or
                                // dead answers none of them. The one exception
                                // is a hand-off already in flight either way:
                                // that is a thing in progress, not a thing to
                                // explain, and a transfer queued behind a return
                                // the watch has not answered yet would cross it.
                                .disabled(awaitingReturn || connectivity.isTransferPending || garmin.isTransferPending)
                            }
                        }

                        // The code and its status line are one unit, closer to
                        // each other than to anything else - the outer stack's
                        // spacing is for separating sections, not a caption
                        // from the thing it captions. The slot still keeps its
                        // height whatever fills it, so withdrawing the code
                        // does not drag the card details up the screen.
                        VStack(spacing: 6) {
                            Group {
                                // Registered elsewhere is checked first: there
                                // *is* a code, it just is not this device's to
                                // use, so it is shown blurred rather than
                                // replaced. Everything else that needs setting
                                // up has no code at all and keeps the panel.
                                // The card is back, the id is not yet: the
                                // watch hands it over when it next connects,
                                // and there is nothing to draw until then -
                                // by construction, not by policy.
                                if awaitingReturn {
                                    awaitingReturnPanel
                                } else if model.isRegisteredElsewhere, let code = model.code {
                                    blurredCode(code)
                                } else if model.needsCardSetup {
                                    setupPanel
                                } else if model.isPhotoRejected, let code = model.code {
                                    rejectedCode(code)
                                } else if let code = model.code {
                                    CheckInCodeView(code: code, maxHeight: Self.codeSlotHeight)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: Self.codeSlotHeight)

                            Group {
                                if awaitingReturn {
                                    EmptyView()
                                } else if model.needsCardSetup {
                                    setupLabel
                                } else if model.isPhotoRejected {
                                    // No countdown: the blur says the code is
                                    // not usable, and timing its next redraw
                                    // says the opposite.
                                    EmptyView()
                                } else if let code = model.code {
                                    CountdownLabel(
                                        code: code,
                                        refreshesEverySecond: model.isLiveCode,
                                        nextRefreshAt: model.nextCodeRefreshAt
                                    )
                                }
                            }
                        }

                        if showsCardDetails {
                            CardSummary(snapshot: snapshot, providerId: model.client.providerId)

                            if let usage = snapshot.usage {
                                UsageRow(usage: usage)
                            }
                        }
                    } else {
                        ContentUnavailableView(
                            "No card yet",
                            systemImage: "creditcard",
                            description: Text("Pull to refresh once you are signed in.")
                        )
                    }

                    StatusFooter(status: model.status)
                }
                .padding()
                .pullRevealedUpdated(model.lastUpdated)
            }
            .toolbar(.hidden, for: .navigationBar)
            // Back from Garmin Connect's picker with a watch: carry on into
            // the hand-off rather than leave the member where they left.
            .onReceive(garmin.$pickerReturnedAt) { returned in
                guard returned != nil, model.cardLocation == .phone, garmin.consumePickerReturn() else { return }
                showTransferSheet = true
            }
            .sheet(isPresented: $showElsewhereSheet) {
                CardElsewhereSheet(onSetUp: {
                        // A beat after the dismissal: two sheets presented from
                        // the same view in one runloop turn and the second is
                        // swallowed.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            showCardSetup = true
                        }
                }, onSignOut: {
                    Task { await model.signOut() }
                })
            }
            .onChange(of: model.isRegisteredElsewhere) { _, elsewhere in
                if !elsewhere { model.hasAnnouncedElsewhere = false }
                announceElsewhereIfNeeded()
            }
            // The first snapshot usually lands after this screen appears, so
            // the offer cannot be made on appearance alone.
            .onChange(of: model.isCardUnregistered) { _, _ in offerSetupIfNeeded() }
            .sheet(isPresented: $showTransferSheet) {
                CustodyProgressSheet(
                    handoff: .toWatch,
                    blocked: TransferBlock.current(model: model, connectivity: connectivity),
                    onConfirm: {},
                    onTransfer: performTransfer
                )
            }
            .sheet(isPresented: $showReclaimSheet) {
                CustodyProgressSheet(handoff: .toPhone, onConfirm: performReclaim, onCancelReturn: cancelReclaim, onForceRemove: forceRemoveDuringReturn, onRestoreFromServer: restoreDuringReturn)
            }
            .sheet(isPresented: $showCardSetup, onDismiss: {
                // Cancelling setup must put the explanation back. The blurred
                // code has no badge and no tap target, so without this the
                // screen is left saying nothing at all - and re-announcing is
                // gated on a flag that has already been spent.
                //
                // Re-checked after the dismissal rather than during it: the
                // state may still be settling if the setup actually succeeded,
                // and two sheets in one runloop turn swallows the second.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    if model.isRegisteredElsewhere {
                        showElsewhereSheet = true
                    }
                }
            }) {
                CardSetupScreen()
            }
            .refreshable { await model.load(forceRefresh: true) }
            .alert(failedVisitTitle, isPresented: failedVisitShown) {
                Button("OK", role: .cancel) { model.dismissFailedVisit() }
            } message: {
                Text(model.failedVisit?.content ?? "")
            }
            .onAppear {
                raiseBrightness()
                announceElsewhereIfNeeded()
                offerSetupIfNeeded()
                model.cardScreenAppeared()
            }
            .onDisappear {
                restoreBrightness()
                model.cardScreenDisappeared()
                // The moment after a reader has seen the code is when the photo
                // status can legitimately flip, so this is where the official
                // app re-reads it. Nothing happens unless it was unresolved.
                Task { await model.refreshPhotoStatusIfUnresolved() }
            }
        }
    }

    /// The reader's reason, as a dialog over the code rather than instead of
    /// it: the official app swaps its QR for a red box, but a code that is
    /// gone cannot be tried again at the desk while the message is read.
    private var failedVisitShown: Binding<Bool> {
        Binding(
            get: { model.failedVisit != nil },
            set: { shown in if !shown { model.dismissFailedVisit() } }
        )
    }

    /// The server's own title where it gave one; the words are the operator's.
    private var failedVisitTitle: String {
        let title = model.failedVisit?.title ?? ""
        return title.isEmpty ? L("Check-in refused") : title
    }

    /// How much room the check-in code takes. Whatever stands in for it uses
    /// the same, so switching between them moves nothing else on the screen.
    private static let codeSlotHeight: CGFloat = 260

    /// Stands in for the code whenever the virtual card is not registered to
    /// this device. Two ways to get here, and they read differently: the card
    /// was activated somewhere else, or it has never been set up at all.
    /// The slot while the watch still holds the id after a reclaim.
    private var awaitingReturnPanel: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.large)
            Text("Waiting for your watch")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("The card is coming back to this iPhone. The watch hands the card's device id back when it next wakes; until then there is no code here.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(16)
    }

    private var setupPanel: some View {
        VStack(spacing: 12) {
            // One calm invitation for both ways in. This is the normal state
            // for anyone on a new phone, not a fault to be flagged in red.
            Image(systemName: "creditcard")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            Text("Set up virtual card on this device")
                .font(.headline)
                .multilineTextAlignment(.center)
            (model.isRegisteredElsewhere
                 ? Text("Your card is active on another device. Setting it up here moves it to this iPhone.")
                 : Text("Confirm your phone number to activate the card on this iPhone."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            // One button, one way forward. "Check again" implied a refresh
            // might change the answer, and it cannot: only setting the card up
            // here does.
            Button("Set up on this iPhone") {
                showCardSetup = true
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: Self.codeSlotHeight)
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Sits where the countdown does, so that line does not vanish either.
    private var setupLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
            (model.isRegisteredElsewhere
                 ? Text("Active on another device")
                 : Text("No code yet - the card is not active on any device"))
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }

    /// The card is on the watch, so the code is on the watch. No mirroring.
    ///
    /// This used to depend on whether the watch seemed to be nearby, which the
    /// phone turns out not to be able to know: reachability only means the
    /// watch app is frontmost, and a check-in only arrives when someone opens
    /// it. Guessing produced a code that came and went for no reason the user
    /// could see. Custody is a fact the phone does know, so it decides.
    @ViewBuilder
    private var cardOnWatchView: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                // The mark of the watch that holds the card: the same one the
                // hand-off sheet offered - Garmin's wordmark, or Apple's symbol.
                if model.client.holderWatchKind == .garmin {
                    WatchChoice.garmin.mark
                } else {
                    Image(systemName: "applewatch")
                        .font(.system(size: 44))
                        .foregroundStyle(Color.accentColor)
                }
                Text(model.client.holderWatchKind == .garmin ? L("Card is on your Garmin") : L("Card is on your Apple Watch"))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Check in from your watch — it works on its own, with or without this phone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                // The action lives where the state is described. "You can do
                // this in Settings" was a sentence doing a button's job.
                Button {
                    showReclaimSheet = true
                } label: {
                    Label("Return to iPhone", systemImage: "iphone")
                        .font(.footnote)
                }
                .buttonStyle(.bordered)
                .padding(.top, 4)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: Self.codeSlotHeight)
            .background(.quaternary.opacity(0.4))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            if let seen = connectivity.lastWatchContactAt {
                Label(
                    "Watch last checked in \(seen.formatted(.relative(presentation: .named)))",
                    systemImage: "applewatch.radiowaves.left.and.right"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let snapshot = model.snapshot {
                CardSummary(snapshot: snapshot, providerId: model.client.providerId)

                if let usage = snapshot.usage {
                    UsageRow(usage: usage)
                }
            }
        }
    }

    /// Identical to the Settings flow on purpose - custody moves only when the
    /// watch confirms, wherever the hand-off started from.
    private func performTransfer(to target: TransferTarget) {
        guard let snapshot = model.snapshot, !model.needsCardSetup else { return }
        switch target {
        case .apple:
            let creds = model.client.storedCredentialsJson() ?? ""
            connectivity.sendTransfer(snapshot: snapshot, credentialsJson: creds)
        case .garmin(let device):
            GarminConnectivity.shared.sendTransfer(snapshot: snapshot, to: device)
        }
        // The watch taken is the member's watch from now on.
        WatchChoice.current = target.kind
    }

    /// Identical to the Settings flow: custody flips locally at once (the
    /// phone is the authority and must not be stranded waiting on a watch in a
    /// drawer), and the sheet reports when the watch confirms it let go - and,
    /// since the id travels with the card, when it has handed the id back.
    /// A return the watch is not answering, ended by force: the revoke, and
    /// the Garmin forgotten along with it. The holder's kind is read from
    /// the links, since custody has already flipped here.
    private func forceRemoveDuringReturn() {
        let fromGarmin = GarminConnectivity.shared.isReclaimPending
        model.revokeFromWatch()
        if fromGarmin {
            GarminConnectivity.shared.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
            GarminConnectivity.shared.forgetHolder()
        } else {
            connectivity.cancelReclaim()
            connectivity.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
        }
    }

    /// The id taken back from the server for a watch the app is gone from:
    /// the client's call decides, and on success the link that was waiting
    /// is let go and the watch told, in case the app ever comes back there.
    private func restoreDuringReturn() async -> Bool {
        let fromGarmin = GarminConnectivity.shared.isReclaimPending
        guard await model.restoreFromServer() else { return false }
        if fromGarmin {
            GarminConnectivity.shared.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
            GarminConnectivity.shared.forgetHolder()
        } else {
            connectivity.cancelReclaim()
            connectivity.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
        }
        return true
    }

    /// The return called off: whichever link was waiting stops, and custody
    /// goes back to the watch that still holds the id.
    /// No code while a return is under way, whatever the identity mode: in
    /// copy mode the phone has no id of its own to miss, so the client's own
    /// test says nothing, and the links' pending flags are what says the
    /// watch has not let go yet.
    private var awaitingReturn: Bool {
        model.isAwaitingInstallationReturn || connectivity.isReclaimPending || garmin.isReclaimPending
    }

    private func cancelReclaim() {
        if GarminConnectivity.shared.isReclaimPending {
            let id = GarminConnectivity.shared.holderDeviceId
            GarminConnectivity.shared.cancelReclaim()
            model.cancelReclaim(watchDeviceId: id, kind: .garmin)
        } else {
            let id = connectivity.lastWatchDeviceId
            connectivity.cancelReclaim()
            model.cancelReclaim(watchDeviceId: id, kind: nil)
        }
    }

    private func performReclaim() {
        let fromGarmin = model.client.holderWatchKind == .garmin
        model.reclaimToPhone()
        if fromGarmin {
            GarminConnectivity.shared.sendReclaim(stamp: model.client.custodyChangedAtMillis)
        } else {
            connectivity.sendReclaim()
        }
    }

    /// Whether the photo, number and usage belong on screen.
    ///
    /// They do whenever a card actually exists - including when it is
    /// registered to another phone. It is still the member's card and the
    /// details are still true; the only thing this device may not offer is a
    /// usable code, and the blur says so. They are withheld only when there is
    /// no card registered anywhere yet, where there would be nothing to show.
    private var showsCardDetails: Bool {
        !model.needsCardSetup || model.isRegisteredElsewhere
    }

    /// The card, present but not this device's to use.
    ///
    /// Blurred hard enough that no reader could lock onto it - the point is to
    /// show that a card exists here without offering a code that would be
    /// refused at the turnstile.
    private func blurredCode(_ code: RenderedCode) -> some View {
        CheckInCodeView(code: code, maxHeight: Self.codeSlotHeight)
            .blur(radius: 14)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            // Nothing over the blur, and no tap target. The sheet cannot be
            // dismissed, so this code is never on screen without the
            // explanation already in front of it - a badge here would only
            // repeat what the sheet is saying, and the blur alone is plain
            // enough. The watch keeps both: there the sheet is dismissable.
    }

    /// Blurred, with the reason on top of it.
    ///
    /// Unlike the registered-elsewhere blur there is no sheet in front of this
    /// one - a rejected photo is not an emergency and does not deserve a modal
    /// on every visit - so the code has to explain itself where it stands, and
    /// carry the way out.
    private func rejectedCode(_ code: RenderedCode) -> some View {
        CheckInCodeView(code: code, maxHeight: Self.codeSlotHeight)
            .blur(radius: 14)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                VStack(spacing: 9) {
                    Image(systemName: "person.crop.circle.badge.xmark")
                        .font(.system(size: 32))
                        .foregroundStyle(.red)
                    Text("Identity check rejected")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text("A reader will turn this code away until your card has a new photo.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Group {
                        if CoreEnvironment.loginDeviceMode == "copy" {
                            // Copy mode never calls SubmitPhotoChange - see
                            // LocalAvatar. The local picture will not clear a
                            // server-side rejection, but burning the quota
                            // from an impersonated id is worse.
                            PhotosPicker(selection: $rejectedAvatarItem, matching: .images) {
                                Text("Change photo")
                            }
                            .onChange(of: rejectedAvatarItem) { _, item in
                                Task { _ = await LocalAvatar.apply(item, model: model, connectivity: connectivity) }
                            }
                        } else {
                            Button("Change photo") { showPhotoChange = true }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 2)
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 14)
            }
            .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
    }

    /// Opens setup when the card is on no device at all.
    ///
    /// A signed-in account with nothing registered has exactly one useful next
    /// action, and making someone find the button for it - on a screen whose
    /// main feature is a panel apologising for having no code - is asking them
    /// to work out what the app already knows. Once per run, like the notice
    /// above; Cancel setup merely dismisses in this state, so an offer that is
    /// not wanted costs a tap.
    private func offerSetupIfNeeded() {
        guard model.isCardUnregistered,
              !model.isRegisteredElsewhere,
              !model.hasOfferedSetup,
              !showCardSetup else { return }
        model.hasOfferedSetup = true
        showCardSetup = true
    }

    /// Shown on arrival at the state, and on returning to a screen that is
    /// still in it - but only once, so switching tabs is not a nag.
    private func announceElsewhereIfNeeded() {
        guard model.isRegisteredElsewhere, !model.hasAnnouncedElsewhere else { return }
        model.hasAnnouncedElsewhere = true
        showElsewhereSheet = true
    }

    /// A dim screen is the most common reason a reader will not scan - but it
    /// is the user's screen, so it is their call. Default on.
    private func raiseBrightness() {
        guard cardFullBrightness else { return }
        previousBrightness = UIScreen.main.brightness
        UIScreen.main.brightness = 1.0
    }

    /// Consumes the captured value, so only a raise that actually took one can
    /// restore it. Without that, turning the setting off left the last captured
    /// brightness to be re-applied on every exit.
    private func restoreBrightness() {
        guard let previousBrightness else { return }
        UIScreen.main.brightness = previousBrightness
        self.previousBrightness = nil
    }
}

struct CountdownLabel: View {
    let code: RenderedCode
    /// True for a code the device re-derives every second. Counting down from
    /// one over and over says nothing, so the label says what is happening.
    var refreshesEverySecond = false
    /// When the next redraw lands; drives the countdown for live codes.
    var nextRefreshAt: Date?

    var body: some View {
        Group {
            if code.isStale {
                label("exclamationmark.triangle", L("Expired - refresh to get a new code"))
                    .foregroundStyle(.orange)
            } else if refreshesEverySecond {
                // The same line the watch shows: when the code redraws, and
                // where the card lives. A TimelineView so only this row ticks
                // each second - the code itself stays on its 5-second cadence.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                        Text("\(String(refreshCountdown(at: context.date)))s")
                            .monospacedDigit()

                        Circle()
                            .frame(width: 5, height: 5)

                        Image(systemName: "iphone")
                        Text("Card on this iPhone")
                    }
                }
                .foregroundStyle(.secondary)
            } else if let remaining = code.secondsRemaining?.intValue {
                label("clock", L("New code in \(String(remaining))s"))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                label("checkmark.circle", L("This code does not expire"))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
    }

    /// Whole seconds until the next redraw, pinned at zero between fires.
    private func refreshCountdown(at date: Date) -> Int {
        guard let nextRefreshAt else { return 0 }
        return max(0, Int(nextRefreshAt.timeIntervalSince(date).rounded(.up)))
    }

    private func label(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text)
        }
    }
}

struct CardSummary: View {
    let snapshot: CardSnapshot
    var providerId: String = ""

    @State private var showPhotoChange = false

    var body: some View {
        VStack(spacing: 14) {
            profileBlock

            // Under the block and centred: tenure is about the person, not the
            // plastic, so it reads better as a caption to the whole card than
            // as a cell in its grid.
            if let memberSince {
                Text(memberSince)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The profile as the watches draw it: the photo on the left - it is the
    /// thing a person at a desk checks, so it gets the stature - and one
    /// column beside it with the name, the number, and the card's art beside
    /// its status and plan. Under those, when the server has something to
    /// say about the photo, what that is.
    ///
    /// One shape in every state, tinted or not: drawing the block the same
    /// whether or not there is a notice is what keeps the rest of the screen
    /// still for the days a photo spends in review.
    private var profileBlock: some View {
        let notice = photoNotice
        return HStack(alignment: .top, spacing: 14) {
            photo
            VStack(alignment: .leading, spacing: 6) {
                if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                    Text(name)
                        .font(.title3.bold())
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let number = snapshot.card.displayNumber {
                    Text(number)
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .top, spacing: 8) {
                    Group {
                        if let urlString = snapshot.card.imageUrl, let url = URL(string: urlString) {
                            CachedRemoteImage(url: url) { cardArtPlaceholder }
                        } else {
                            // No artwork from the provider (the demo has none):
                            // a neutral card stands in where the real one would be.
                            cardArtPlaceholder
                        }
                    }
                    .frame(width: 84, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(L(String.LocalizationValue(snapshot.card.status.name.capitalized)))
                                .font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(statusColor.opacity(0.18))
                                .foregroundStyle(statusColor)
                                .clipShape(Capsule())
                            if snapshot.card.isVirtualOnly?.boolValue == true {
                                Text("Virtual")
                                    .font(.caption)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(.purple.opacity(0.18))
                                    .foregroundStyle(.purple)
                                    .clipShape(Capsule())
                            }
                            if snapshot.card.loyaltyEnabled?.boolValue == true {
                                Image(systemName: "star.fill")
                                    .font(.caption)
                                    .foregroundStyle(.yellow)
                            }
                        }
                        if let plan = snapshot.card.planName {
                            Text(plan)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        if let validUntil {
                            Text(validUntil)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let notice {
                    Text(notice.text)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(notice.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(notice.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(notice?.color.opacity(0.12) ?? .clear)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .onTapGesture { if notice?.opensPhotoChange == true { showPhotoChange = true } }
        .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
    }

    private var photo: some View {
        avatar
            .frame(width: 110, height: 110)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.quaternary, lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                if isPhotoVerified {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 34))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .offset(x: -2, y: -2)
                }
            }
    }

    /// A neutral card, for when the provider sends no artwork.
    private var cardArtPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(LinearGradient(colors: [Color(.systemGray3), Color(.systemGray5)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "creditcard.fill")
                .font(.title2)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    /// Matched on the Kotlin enum's `name` for the same reason `CodeRenderer`
    /// does: the bridged Swift case names are a mangling away from wrong.
    private var isPhotoVerified: Bool {
        snapshot.photoVerificationStatus?.name == "VERIFIED"
    }

    /// Nothing for a verified photo: that is the normal case, and announcing
    /// that nothing is wrong is not worth a box.
    private var photoNotice: (text: String, detail: String, color: Color, opensPhotoChange: Bool)? {
        switch snapshot.photoVerificationStatus?.name {
        case "UNVERIFIED", "REVERIFICATION":
            // A capture settled what this status means. The server really does
            // return Unverified after a photo change - this is not the app's
            // own optimistic guess - but it is advice, not a block. "Photo
            // pending validation" read as a card that would not work, so a
            // visit where staff asked for nothing looked like a contradiction.
            // The operator's own wording says what actually happens.
            return (
                L("Photo verification required"),
                L("Show your ID on your first visit with the virtual card"),
                .orange,
                false
            )
        case "REJECTED":
            // In copy mode the tap would open the wizard, and the wizard is
            // the thing copy mode exists to avoid; the code overlay carries
            // the local change instead.
            return (
                L("Identity check was rejected"),
                L("Update your photo, then bring your ID to your next visit"),
                .red,
                CoreEnvironment.loginDeviceMode != "copy"
            )
        default:
            return nil
        }
    }

    /// API photo URL first, then the locally chosen avatar, then a placeholder.
    @ViewBuilder
    private var avatar: some View {
        if let urlString = snapshot.card.photoUrl, let url = URL(string: urlString) {
            CachedRemoteImage(url: url, contentMode: .fill) {
                // Falls back to whatever was chosen locally while the server
                // photo is unavailable, rather than to a grey circle.
                if let stored = AvatarStore.load(for: providerId, account: accountId) {
                    Image(uiImage: stored)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    avatarPlaceholder
                }
            }
        } else if let stored = AvatarStore.load(for: providerId, account: accountId) {
            Image(uiImage: stored)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            avatarPlaceholder
        }
    }

    /// Who the stored face has to belong to - a different member's avatar is
    /// discarded rather than shown.
    private var accountId: String? { snapshot.member?.id ?? snapshot.card.id }

    private var avatarPlaceholder: some View {
        Image(systemName: "person.crop.circle.fill")
            .resizable()
            .aspectRatio(contentMode: .fill)
            .foregroundStyle(.secondary)
    }

    private var statusColor: Color {
        switch snapshot.card.status.name {
        case "ACTIVE": return .green
        case "SUSPENDED": return .orange
        case "EXPIRED": return .red
        default: return .secondary
        }
    }

    private var memberSince: String? {
        guard let millis = snapshot.card.activatedAtMillis?.int64Value else { return nil }
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        return L("Member since \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Localization.locale)))")
    }

    private var validUntil: String? {
        guard let millis = snapshot.card.validUntilMillis?.int64Value else { return nil }
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        return L("Valid until \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Localization.locale)))")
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
                    Text("\(String(usage.visitsUsed)) of \(String(allowed))")
                } else {
                    Text("\(Int(usage.visitsUsed)) visits")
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

    var body: some View {
        Group {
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
        }
        .font(.caption)
    }
}

