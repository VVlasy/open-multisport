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
    @State private var hasAnnouncedElsewhere = false
    @State private var showCardSetup = false
    @AppStorage("cardFullBrightness") private var cardFullBrightness = true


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
                        if showsCardDetails, connectivity.isWatchAppInstalled {
                            HStack {
                                Spacer()
                                Button {
                                    showTransferSheet = true
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("Transfer to Apple Watch")
                                        TransferToWatchGlyph(size: 14)
                                    }
                                    .font(.footnote)
                                }
                                // Present but dead while the card belongs to
                                // another phone: handing it on would only put a
                                // second unusable code on a wrist.
                                .disabled(model.isRegisteredElsewhere)
                            }
                        }

                        if showsCardDetails {
                            PhotoVerificationBanner(snapshot: snapshot)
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
                                if model.isRegisteredElsewhere, let code = model.code {
                                    blurredCode(code)
                                } else if model.needsCardSetup {
                                    setupPanel
                                } else if let code = model.code {
                                    CheckInCodeView(code: code, maxHeight: Self.codeSlotHeight)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: Self.codeSlotHeight)

                            Group {
                                if model.needsCardSetup {
                                    setupLabel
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
                if !elsewhere { hasAnnouncedElsewhere = false }
                announceElsewhereIfNeeded()
            }
            .sheet(isPresented: $showTransferSheet) {
                CustodyProgressSheet(handoff: .toWatch, onConfirm: performTransfer)
            }
            .sheet(isPresented: $showReclaimSheet) {
                CustodyProgressSheet(handoff: .toPhone, onConfirm: performReclaim)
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
            .onAppear {
                raiseBrightness()
                announceElsewhereIfNeeded()
            }
            .onDisappear(perform: restoreBrightness)
        }
    }

    /// How much room the check-in code takes. Whatever stands in for it uses
    /// the same, so switching between them moves nothing else on the screen.
    private static let codeSlotHeight: CGFloat = 260

    /// Stands in for the code whenever the virtual card is not registered to
    /// this device. Two ways to get here, and they read differently: the card
    /// was activated somewhere else, or it has never been set up at all.
    private var setupPanel: some View {
        VStack(spacing: 12) {
            Image(systemName: model.isRegisteredElsewhere
                  ? "iphone.badge.exclamationmark"
                  : "creditcard.trianglebadge.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(model.isRegisteredElsewhere ? .red : Color.accentColor)
            Text(model.isRegisteredElsewhere
                 ? "Card is on another device"
                 : "Set up your virtual card")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(model.isRegisteredElsewhere
                 ? "Your card is registered to a different phone, so this iPhone and your Apple Watch both stay dark. Setting it up here moves it, and the other device stops working."
                 : "Confirm your phone number to activate the card on this iPhone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Set up on this iPhone") {
                    showCardSetup = true
                }
                .buttonStyle(.borderedProminent)
                Button("Check again") {
                    Task { await model.load(forceRefresh: true) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: Self.codeSlotHeight)
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Sits where the countdown does, so that line does not vanish either.
    private var setupLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
            Text(model.isRegisteredElsewhere
                 ? "Registered to another device"
                 : "No code yet - the card is not active on any device")
        }
        .font(.footnote)
        .foregroundStyle(model.isRegisteredElsewhere ? .red : .secondary)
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
                Image(systemName: "applewatch")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.accentColor)
                Text("Card is on your Apple Watch")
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
    private func performTransfer() {
        guard let snapshot = model.snapshot, !model.needsCardSetup else { return }
        let creds = model.client.storedCredentialsJson() ?? ""
        connectivity.sendTransfer(snapshot: snapshot, credentialsJson: creds)
    }

    /// Identical to the Settings flow: custody flips locally at once (the
    /// phone is the authority and must not be stranded waiting on a watch in a
    /// drawer), and the sheet reports when the watch confirms it let go.
    private func performReclaim() {
        model.reclaimToPhone()
        connectivity.sendReclaim()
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

    /// Shown on arrival at the state, and on returning to a screen that is
    /// still in it - but only once, so switching tabs is not a nag.
    private func announceElsewhereIfNeeded() {
        guard model.isRegisteredElsewhere, !hasAnnouncedElsewhere else { return }
        hasAnnouncedElsewhere = true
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
                label("exclamationmark.triangle", "Expired - refresh to get a new code")
                    .foregroundStyle(.orange)
            } else if refreshesEverySecond {
                // The same line the watch shows: when the code redraws, and
                // where the card lives. A TimelineView so only this row ticks
                // each second - the code itself stays on its 5-second cadence.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                        Text("\(refreshCountdown(at: context.date))s")
                            .monospacedDigit()

                        Circle()
                            .frame(width: 5, height: 5)

                        Image(systemName: "iphone")
                        Text("Card on this iPhone")
                    }
                }
                .foregroundStyle(.secondary)
            } else if let remaining = code.secondsRemaining?.intValue {
                label("clock", "New code in \(remaining)s")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                label("checkmark.circle", "This code does not expire")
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

    var body: some View {
        VStack(spacing: 14) {
            // The photo is what a human at the desk actually checks, so it gets
            // the centre of the screen and the most room.
            avatar
                .frame(width: 132, height: 132)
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

            if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                Text(name)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
            }

            // The artwork is decoration; the facts beside it are what matters,
            // so it shrinks to a thumbnail and the details get the width.
            HStack(alignment: .center, spacing: 12) {
                if let urlString = snapshot.card.imageUrl, let url = URL(string: urlString) {
                    CachedRemoteImage(url: url) {
                        // Reads as "a card we have not drawn yet" rather than
                        // as a broken rectangle.
                        ZStack {
                            RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                            Image(systemName: "creditcard")
                                .font(.title2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    // Tall enough to stand shoulder to shoulder with the four
                    // text rows beside it, not a thumbnail. Width follows from
                    // the card's own aspect ratio, capped so the text keeps room.
                    .frame(height: 92)
                    .frame(maxWidth: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                // Two full-width rows instead of a stack of narrow ones: each
                // pairs a left-aligned fact with a right-aligned one, so the
                // space between them is spanned rather than left blank.
                VStack(spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        if let number = snapshot.card.displayNumber {
                            Text(number)
                                .font(.system(.subheadline, design: .monospaced))
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Text(snapshot.card.status.name.capitalized)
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
                    }

                    HStack(alignment: .firstTextBaseline) {
                        if let plan = snapshot.card.planName {
                            Text(plan)
                                .font(.subheadline.weight(.medium))
                        }
                        Spacer()
                        if let validUntil {
                            Text(validUntil)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }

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

    /// Matched on the Kotlin enum's `name` for the same reason `CodeRenderer`
    /// does: the bridged Swift case names are a mangling away from wrong.
    private var isPhotoVerified: Bool {
        snapshot.photoVerificationStatus?.name == "VERIFIED"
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
        return "Member since \(date.formatted(date: .abbreviated, time: .omitted))"
    }

    private var validUntil: String? {
        guard let millis = snapshot.card.validUntilMillis?.int64Value else { return nil }
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        return "Valid until \(date.formatted(date: .abbreviated, time: .omitted))"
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

struct PhotoVerificationBanner: View {
    let snapshot: CardSnapshot
    @State private var showPhotoChange = false

    var body: some View {
        if let status = snapshot.photoVerificationStatus {
            switch status {
            case .unverified, .reverification:
                bannerView(
                    icon: "person.crop.circle.badge.clock",
                    text: "Photo pending validation",
                    color: .orange
                )
            case .rejected:
                bannerView(
                    icon: "person.crop.circle.badge.xmark",
                    text: "Identity check rejected — tap to change photo",
                    color: .red
                )
                .onTapGesture { showPhotoChange = true }
                .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
            case .verified:
                // Nothing to say. A verified photo is the normal case, and a
                // full-width green bar to announce that nothing is wrong just
                // pushes the card down the screen. The tick on the photo in
                // `CardSummary` carries it instead.
                EmptyView()
            default:
                EmptyView()
            }
        }
    }

    private func bannerView(icon: String, text: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(color.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10))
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

