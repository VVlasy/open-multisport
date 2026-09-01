import Shared
import SwiftUI
import WatchKit

/// The whole point of the project: the check-in code, on the wrist, in one tap.
struct WatchCardScreen: View {
    @EnvironmentObject private var model: WatchCardModel

    /// Anchors for the two things worth jumping between.
    private enum Anchor: Hashable { case code, profile }

    @State private var showUnavailableSheet = false
    /// Whole turns of the refresh glyph. Counting turns rather than setting an
    /// angle keeps every spin a complete revolution, so it never stops askew.
    @State private var refreshTurns = 0
    /// Deliberately never reset while the app runs. On the phone the equivalent
    /// state is rare and sticky, so announcing on every arrival is fine. Here
    /// "the phone is not nearby" comes and goes all day - re-announcing each
    /// time would be a nag, so it is said once and then left to the banner.
    @State private var hasAnnouncedUnavailable = false

    /// The link's type size, and the row height derived from it. Both offsets
    /// below are expressed in these rather than in pixels picked by eye, so
    /// they stay proportionate if the label ever changes size.
    private static let topRowFontSize: CGFloat = 13
    private static var topRowHeight: CGFloat { topRowFontSize * 1.25 }

    /// The link sits in the strip the clock lives in; the code starts directly
    /// below it.
    ///
    /// A toolbar item is not that strip - watchOS gives it a row of its own
    /// *under* the time, which is what kept leaving a gap. The strip is safe
    /// area, so the only way in is to ignore it and then pad the content back
    /// down by exactly the inset that was ignored: the link draws beside the
    /// clock, the code starts where it always did, and nothing overlaps.
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                // Sibling of the button, not a child of it: the two are laid
                // out independently, so nudging the glyph can never drag the
                // code with it.
                content
                    // The safe-area inset alone leaves the code under the strip
                    // the clock and the glyph share, so it clears two of those
                    // rows rather than just the inset.
                    .padding(.top, geometry.safeAreaInsets.top + Self.topRowHeight * 2)

                Button(action: model.refresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: Self.topRowFontSize))
                        .foregroundStyle(.blue)
                        .rotationEffect(.degrees(Double(refreshTurns) * 360))
                }
                .buttonStyle(.plain)
                // The display curves away at the edge, so the glyph needs a
                // character's worth of room to survive the corner.
                .padding(.leading, Self.topRowFontSize * 1.3)
                .padding(.top, Self.topRowHeight * 0.5)
            }
        }
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $showUnavailableSheet) { unavailableSheet }
        // A sheet explaining why there is no code must not outlive the reason.
        // The phone coming back while it is open would otherwise leave a
        // warning sitting over a perfectly good code.
        .onChange(of: model.canShowCode) { _, canShow in
            if canShow { showUnavailableSheet = false }
        }
        // A revoke arriving while the sheet is open changes what it should
        // say, so it is re-announced with the new reason rather than left
        // showing the old one.
        .onChange(of: model.isRevoked) { _, revoked in
            if revoked {
                hasAnnouncedUnavailable = false
                announceUnavailableIfNeeded()
            }
        }
        .onAppear { announceUnavailableIfNeeded() }
        .onChange(of: model.isRefreshing) { _, refreshing in
            if refreshing { spinRefreshGlyph() }
        }
        .onChange(of: model.canShowCode) { _, canShow in
            if !canShow { announceUnavailableIfNeeded() }
        }
    }

    private var content: some View {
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
                if let code = model.code {
                    // The card is here either way - what changes is whether
                    // this watch may use it. Unavailable states blur the code
                    // and say why above it, rather than replacing the screen:
                    // the name and photo below stay true regardless.
                    if !model.canShowCode {
                        unavailableBanner
                    }

                    Group {
                        if model.isConfirmingPhone {
                            checkingView
                        } else if model.canShowCode {
                            // As large as the screen will take. The code is the
                            // reason the app exists, and module size is what
                            // decides whether a reader locks on at arm's length.
                            CheckInCodeView(code: code, maxHeight: 150)
                        } else {
                            blurredCode(code)
                        }
                    }
                    .id(Anchor.code)

                    // One quiet line, not a stack of badges. At a turnstile the
                    // code is the only thing that matters; everything else is
                    // there to be glanced at, not read. Withheld when the code
                    // is blurred - a countdown for a code nobody can scan is
                    // noise, and the banner above already said why.
                    if model.canShowCode {
                        statusLine(for: code)
                    }

                    // Who the card belongs to, for the person checking it.
                    profile
                        .id(Anchor.profile)

                    if let usage = model.snapshot?.usage {
                        UsageCaption(usage: usage)
                    }

                } else {
                    noCardView
                }
            }
            .padding(.horizontal, 2)
        }

    }

    @ViewBuilder
    private func statusLine(for code: RenderedCode) -> some View {
        if code.isStale {
            Label("Expired", systemImage: "exclamationmark.triangle")
                .font(.caption2)
                .foregroundStyle(.orange)
        } else if model.isLiveCode {
            // One quiet line, two facts: when the code redraws, and where the
            // card lives. A TimelineView so only this row re-renders each
            // second - the 5-second model tick exists precisely so the rest
            // of the screen does not.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                    Text("\(refreshCountdown(at: context.date))s")
                        .monospacedDigit()

                    Circle()
                        .frame(width: 5, height: 5)

                    Image(systemName: model.isTransferred ? "applewatch" : "iphone")
                    Text(model.isTransferred ? "Card on this watch" : "Card on iPhone")
                }
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            }
        } else if let remaining = code.secondsRemaining?.intValue {
            Text("\(remaining)s")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    /// Whole seconds until the next redraw, pinned at zero if the ticker is
    /// between fires (or stalled - zero is also the honest answer there).
    private func refreshCountdown(at date: Date) -> Int {
        guard let target = model.nextCodeRefreshAt else { return 0 }
        return max(0, Int(target.timeIntervalSince(date).rounded(.up)))
    }

    /// Design B, second pass: the photo spans the block's full height on the
    /// left - it is the thing a human checks, so it gets the stature - and the
    /// right half stacks name, number, then the card image with its status.
    private var profile: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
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
                .frame(width: 60, height: 60)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    if let name = model.holderName {
                        Text(name)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    if let number = model.snapshot?.card.displayNumber {
                        Text(number)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 5) {
                        Group {
                            if let art = model.cardArt {
                                Image(uiImage: art)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                                    Image(systemName: "creditcard")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .frame(width: 42, height: 27)
                        .clipShape(RoundedRectangle(cornerRadius: 3))

                        VStack(alignment: .leading, spacing: 0) {
                            Text(statusText)
                                .foregroundStyle(statusColor)
                            if let plan = model.snapshot?.card.planName {
                                Text(plan)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    }
                    .padding(.top, 1)
                }

                Spacer(minLength: 0)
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

    private var statusText: String {
        (model.snapshot?.card.status.name ?? "").capitalized
    }

    private var statusColor: Color {
        switch model.snapshot?.card.status.name {
        case "ACTIVE": return .green
        case "SUSPENDED": return .orange
        case "EXPIRED": return .red
        default: return .secondary
        }
    }

    /// Stands in for the code while the watch is still deciding whether the
    /// phone is around. Sized to the code exactly, so settling either way
    /// leaves everything below it where it was.
    private var checkingView: some View {
        VStack(spacing: 8) {
            ProgressView()
            Text("Looking for your iPhone")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }

    /// The card is on the phone and the phone is not here.
    ///
    /// Yellow, not red: nothing is wrong and nothing has been taken away - the
    /// watch is a mirror in this mode, and a mirror needs the thing it reflects.
    /// Sits above the code so the reason is read before the blur is puzzled at.
    private var unavailableBanner: some View {
        Label(model.unavailableTitle,
              systemImage: model.unavailableIsSerious ? "exclamationmark.triangle.fill" : "iphone")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(model.unavailableIsSerious ? .red : .yellow)
            .multilineTextAlignment(.center)
            .padding(.top, 2)
    }

    /// The card, present but not this watch's to use.
    ///
    /// Blurred past anything a reader could lock onto: in mirror mode the
    /// phone is the holder, and offering a scannable code here is exactly the
    /// duplicate that custody exists to prevent.
    private func blurredCode(_ code: RenderedCode) -> some View {
        CheckInCodeView(code: code, maxHeight: 150)
            .blur(radius: 10)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                Image(systemName: model.unavailableIsSerious ? "exclamationmark.triangle.fill" : "iphone.gen3")
                    .font(.system(size: 20))
                    .foregroundStyle(model.unavailableIsSerious ? .red : .yellow)
                    .padding(10)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .contentShape(Rectangle())
            .onTapGesture { showUnavailableSheet = true }
    }

    /// The same words the screen used to be replaced by, now a sheet.
    private var unavailableSheet: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: model.unavailableIsSerious ? "exclamationmark.triangle.fill" : "iphone.gen3")
                    .font(.title2)
                    .foregroundStyle(model.unavailableIsSerious ? .red : .yellow)
                Text(model.unavailableTitle)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(model.unavailableDetail)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                // No retry at all here. Every one of these states already has
                // the card - what is missing is permission to use it, and no
                // amount of asking supplies that. Retrying belongs to the one
                // case where there is genuinely nothing loaded yet, and that
                // is the empty state's button, not this sheet's.
            }
            .padding(.horizontal, 4)
        }
    }

    /// One turn, then another if the refresh is still going. Chaining whole
    /// turns rather than looping an animation means it always lands upright.
    private func spinRefreshGlyph() {
        withAnimation(.linear(duration: WatchCardModel.minimumSpin)) {
            refreshTurns += 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + WatchCardModel.minimumSpin) {
            if model.isRefreshing { spinRefreshGlyph() }
        }
    }

    private func announceUnavailableIfNeeded() {
        // Revoke used to be excluded here because it had a screen of its own
        // to announce it. Now every unavailable reason wears the same clothes -
        // banner, blurred code, one sheet - so the sheet speaks for all of
        // them and its own wording says which it is.
        guard model.code != nil,
              !model.canShowCode,
              !hasAnnouncedUnavailable else { return }
        hasAnnouncedUnavailable = true
        showUnavailableSheet = true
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
