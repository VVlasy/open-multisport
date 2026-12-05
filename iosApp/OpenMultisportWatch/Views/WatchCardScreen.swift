import Shared
import SwiftUI
import WatchKit

/// The whole point of the project: the check-in code, on the wrist, in one tap.
struct WatchCardScreen: View {
    @EnvironmentObject private var model: WatchCardModel

    /// Anchors for the two things worth jumping between.
    private enum Anchor: Hashable { case top, code, profile }

    @State private var showUnavailableSheet = false
    /// Whole turns of the refresh glyph. Counting turns rather than setting an
    /// angle keeps every spin a complete revolution, so it never stops askew.
    @State private var refreshTurns = 0
    /// Whether a spin is already running, so a press during one does not start
    /// a second that fights it.
    @State private var isSpinning = false

    /// The photo, filling the screen: opened by a tap on the avatar, closed
    /// by a tap anywhere or by itself after five seconds.
    @State private var showPhoto = false
    /// The photo's two places - the small circle in the profile and the
    /// whole screen - share a geometry, so opening it is the circle growing
    /// into the screen and closing it the screen shrinking back, the way a
    /// window docks.
    @Namespace private var photoSpace
    private static let photoZoom = Animation.spring(response: 0.42, dampingFraction: 0.86)
    /// When the avatar was last tapped. The screen's own tap - the jump to
    /// the code or the profile - fires for the same touch, in no promised
    /// order, so it waits a beat and stands down if the photo was the target.
    @State private var photoTapAt = Date.distantPast
    /// How plainly the chevron under the code is drawn: one at rest, gone
    /// once the column has scrolled by a little, and nothing at all when
    /// there is nothing below to scroll to. Rounded to a tenth so the screen
    /// is not re-evaluated for every pixel of a scroll.
    @State private var hintOpacity: Double = 0
    /// For watchOS 10, which has no scroll geometry callback: the content's
    /// top edge in the scroll view's space when first laid out, which is
    /// where it rests.
    @State private var restTop: CGFloat?
    private static let scrollSpace = "card"

    /// The link's type size, and the row height derived from it. Both offsets
    /// below are expressed in these rather than in pixels picked by eye, so
    /// they stay proportionate if the label ever changes size.
    private static let topRowFontSize: CGFloat = 13
    private static var topRowHeight: CGFloat { topRowFontSize * 1.25 }

    /// The refresh control sits beside the clock, in the toolbar slot the
    /// system puts controls in.
    ///
    /// It used to be drawn *into* that strip by ignoring the top safe area and
    /// laying the glyph over it. It looked right and could not be pressed: the
    /// strip belongs to the system, which takes the touch for its own
    /// scroll-to-top, so the button was a picture of a button. A real toolbar
    /// item costs no height, sits where the old one appeared to, and works.
    var body: some View {
        ZStack {
            NavigationStack {
                content
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { refreshButton }
                    }
            }
            // Over the lot, toolbar included: the photo, as big as the
            // screen, for the person checking it. A tap anywhere puts it
            // away; so does its own five-second timer.
            if showPhoto, let avatar = model.avatar {
                fullScreenPhoto(avatar)
                    .zIndex(1)
            }
        }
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
                model.hasAnnouncedUnavailable = false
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

    private var refreshButton: some View {
        Button {
            // Spun from the press, not from the model's flag. The feedback is
            // for the tap - it has to happen even when the refresh itself
            // finishes instantly, or is a fire-and-forget message to a phone
            // that will answer in its own time.
            spinRefreshGlyph()
            model.refresh()
        } label: {
            // The system's own symbol rotation where the OS has it: it spins
            // the glyph around its optical centre, which no amount of manual
            // frame arithmetic quite matched - the hand-rolled rotationEffect
            // always wobbled slightly off-axis. The old path stays for
            // watchOS 10.
            Group {
                if #available(watchOS 11.0, *) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: Self.topRowFontSize))
                        .foregroundStyle(.blue)
                        .symbolEffect(.rotate.byLayer, options: .nonRepeating, value: refreshTurns)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: Self.topRowFontSize))
                        .foregroundStyle(.blue)
                        .frame(width: 22, height: 22)
                        .rotationEffect(.degrees(Double(refreshTurns) * 360))
                }
            }
            .frame(width: 34, height: 22)
        }
        .buttonStyle(.plain)
        // A 13-point glyph is a small thing to hit on a wrist, so the target is
        // the padded box around it rather than the arrow itself.
        .contentShape(Rectangle())
        // Lifted with the content: the toolbar sits the glyph lower in the
        // strip than the clock, which left it looking like a second row rather
        // than part of the same one.
        .offset(y: -Self.topRowHeight * 0.75)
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
                        // The upper zone goes to the very top, not to the top
                        // of the code: the banner explaining why a code is
                        // withheld lives above it, and stopping short of that
                        // hid the answer to the question the tap was asking.
                        let wantsTop = event.location.y < screenHeight * 2 / 3
                        // A beat later, so a tap that opened the photo does
                        // not also drag the column about underneath it.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            guard Date().timeIntervalSince(photoTapAt) > 0.5 else { return }
                            withAnimation {
                                proxy.scrollTo(
                                    wantsTop ? Anchor.top : Anchor.profile,
                                    anchor: wantsTop ? .top : .bottom
                                )
                            }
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
                        } else if model.isPhoneAwayState {
                            // No blurred code here: a blur reads as "almost
                            // usable", and with the phone gone the mirror has
                            // nothing to almost show. The banner above says
                            // why; this slot just holds the shape.
                            phoneAwayView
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

                    // Behind the phone's developer mode, as sent with every
                    // payload: the wrist's own diagnostics. Its tap is noted
                    // like the photo's, so the screen's jump stands down.
                    if model.isDeveloper {
                        NavigationLink {
                            WatchDeveloperScreen()
                        } label: {
                            Label("Developer", systemImage: "wrench.and.screwdriver")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .simultaneousGesture(TapGesture().onEnded { photoTapAt = Date() })
                        .padding(.top, 4)
                    }

                } else {
                    noCardView
                }
            }
            .padding(.horizontal, 2)
            // The anchor for a tap up top is the content itself. A zero-height
            // spacer would have done as well, except that a stack with spacing
            // still spaces it - which is a row of empty screen above the code,
            // paid for a view with nothing in it.
            .id(Anchor.top)
            // watchOS 10's way of learning the scroll: where the content's top
            // edge is, against where it was first laid out. Later systems
            // are told directly, below, and this reading goes unused there.
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: ContentEdgeKey.self,
                        value: ContentEdge(top: geometry.frame(in: .named(Self.scrollSpace)).minY, height: geometry.size.height)
                    )
                }
            )
        }
        .coordinateSpace(name: Self.scrollSpace)
        .modifier(ScrollWatcher(onScroll: noteScroll, fallback: noteContentEdge))
        // A chevron at the foot of the screen while the column is at rest,
        // as the Wear and Garmin screens have one between the code and the
        // bent line: there is more below. Gone as soon as the scroll says
        // the person knows, and never over a withheld code.
        .overlay(alignment: .bottom) {
            if model.code != nil, model.canShowCode {
                // On the screen's own bottom edge, not the scroll view's: the
                // view stops short of the rounded corners, and a fade that
                // ended there hung above the edge with the chevron on it.
                scrollHint
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        // The navigation bar reserves a strip whether or not it draws anything
        // in it, and with only a toolbar glyph up there most of that strip is
        // empty. Pulling the content back up through it buys the code real
        // module size, which is what decides whether a reader locks on.
        .padding(.top, -Self.topRowHeight * 1.4)

    }

    private var scrollHint: some View {
        ZStack(alignment: .bottom) {
            // The profile's top row may already be peeking in under the
            // chevron; a short fade to the background keeps it legible there,
            // as the system dims what slides under the clock.
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .frame(height: 34)
            Image(systemName: "chevron.compact.down")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 5)
        }
        .frame(maxWidth: .infinity)
        .opacity(hintOpacity)
        .allowsHitTesting(false)
    }

    /// How far the column has scrolled from rest, and by how much its content
    /// overruns the screen - from the system where it tells us, else from the
    /// content's edge.
    private func noteScroll(scrolled: CGFloat, overflow: CGFloat) {
        let opacity = overflow > 8 ? min(1, max(0, 1 - scrolled / 30)) : 0
        let rounded = (opacity * 10).rounded() / 10
        if rounded != hintOpacity { hintOpacity = rounded }
    }

    private func noteContentEdge(_ edge: ContentEdge) {
        if restTop == nil { restTop = edge.top }
        let rest = restTop ?? edge.top
        noteScroll(scrolled: max(0, rest - edge.top), overflow: edge.height - WKInterfaceDevice.current().screenBounds.height)
    }

    /// The photo over everything, the screen's own size and shape. It leaves
    /// on a tap, or on its own after five seconds; the timer is the view's,
    /// so a tap that removes the view cancels it.
    private func fullScreenPhoto(_ avatar: UIImage) -> some View {
        ZStack {
            // The backdrop fades; the picture itself travels from the circle.
            Color.black
                .ignoresSafeArea()
                .transition(.opacity)
            GeometryReader { geometry in
                Image(uiImage: avatar)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    // Thirty points of corner: a circle at the profile's
                    // sixty, and the screen's own rounding at full size.
                    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .matchedGeometryEffect(id: "photo", in: photoSpace)
            }
            .ignoresSafeArea()
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(Self.photoZoom) { showPhoto = false } }
        .task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { withAnimation(Self.photoZoom) { showPhoto = false } }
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
                    Text("\(String(refreshCountdown(at: context.date)))s")
                        .monospacedDigit()

                    Circle()
                        .frame(width: 5, height: 5)

                    Image(systemName: model.isTransferred ? "applewatch" : "iphone")
                    model.isTransferred ? Text("Card on this watch") : Text("Card on iPhone")
                }
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            }
        } else if let remaining = code.secondsRemaining?.intValue {
            Text("\(String(remaining))s")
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
                    if showPhoto {
                        // The circle has left for the screen; its place is kept.
                        Color.clear
                    } else if let avatar = model.avatar {
                        Image(uiImage: avatar)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .clipShape(Circle())
                            .matchedGeometryEffect(id: "photo", in: photoSpace)
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 60, height: 60)
                .clipShape(Circle())
                // A tap on the photo shows it the size of the screen, for the
                // person at the desk comparing it with a face. Only a real
                // photo: the placeholder has nothing to enlarge.
                .contentShape(Circle())
                .onTapGesture {
                    guard model.avatar != nil else { return }
                    photoTapAt = Date()
                    withAnimation(Self.photoZoom) { showPhoto = true }
                }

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
    /// The settled "phone is gone" slot: same footprint as the code, calm
    /// glyph, no blur. The spinner belongs to *looking*; this is *found gone*.
    private var phoneAwayView: some View {
        VStack(spacing: 8) {
            Image(systemName: "iphone.slash")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }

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
    /// One full turn, and more while the refresh is still running.
    ///
    /// Counting whole turns rather than setting an angle is what keeps every
    /// spin a complete revolution: it never stops askew, and a press during a
    /// spin is ignored rather than starting a second one that fights it.
    private func spinRefreshGlyph() {
        guard !isSpinning else { return }
        isSpinning = true
        turnRefreshGlyph()
    }

    private func turnRefreshGlyph() {
        withAnimation(.linear(duration: WatchCardModel.minimumSpin)) {
            refreshTurns += 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + WatchCardModel.minimumSpin) {
            if model.isRefreshing {
                turnRefreshGlyph()
            } else {
                isSpinning = false
            }
        }
    }

    private func announceUnavailableIfNeeded() {
        // Revoke used to be excluded here because it had a screen of its own
        // to announce it. Now every unavailable reason wears the same clothes -
        // banner, blurred code, one sheet - so the sheet speaks for all of
        // them and its own wording says which it is.
        guard model.code != nil,
              !model.canShowCode,
              !model.hasAnnouncedUnavailable else { return }
        model.hasAnnouncedUnavailable = true
        showUnavailableSheet = true
    }



    private var noCardView: some View {
        VStack(spacing: 8) {
            Image(systemName: model.isSignedOut
                  ? "person.crop.circle.badge.questionmark"
                  : "iphone.radiowaves.left.and.right")
                .font(.title2)
            (model.isSignedOut
                 ? Text("Signed out. Sign in on your iPhone to use your card here.")
                 : Text("Open the app on your iPhone to send your card here."))
                .font(.caption2)
                .multilineTextAlignment(.center)
            // Nothing to retry while there is no account: a refresh would ask
            // a signed-out phone for a card it does not have, and answer with
            // the same screen.
            if !model.isSignedOut {
                Button("Try again", action: model.refresh)
                    .font(.caption2)
            }
        }
        .padding(.top, 12)
    }
}

/// The content's top edge in the scroll view's space, and its height: the
/// watchOS 10 reading of a scroll.
private struct ContentEdge: Equatable {
    var top: CGFloat = 0
    var height: CGFloat = 0
}

private struct ContentEdgeKey: PreferenceKey {
    static var defaultValue = ContentEdge()
    static func reduce(value: inout ContentEdge, nextValue: () -> ContentEdge) { value = nextValue() }
}

/// Tells [onScroll] how far the scroll view has scrolled from rest and by
/// how much its content overruns it: from the system's scroll geometry where
/// there is one (watchOS 11), else from the content edge the preference
/// carries, handed to [fallback] to work out against where it rests.
private struct ScrollWatcher: ViewModifier {
    let onScroll: (_ scrolled: CGFloat, _ overflow: CGFloat) -> Void
    let fallback: (ContentEdge) -> Void

    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.onScrollGeometryChange(for: ScrollReading.self) { geometry in
                ScrollReading(
                    scrolled: geometry.contentOffset.y + geometry.contentInsets.top,
                    overflow: geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.containerSize.height
                )
            } action: { _, reading in
                onScroll(reading.scrolled, reading.overflow)
            }
        } else {
            content.onPreferenceChange(ContentEdgeKey.self) { edge in fallback(edge) }
        }
    }

    private struct ScrollReading: Equatable {
        var scrolled: CGFloat
        var overflow: CGFloat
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
            Text("\(Int(usage.visitsUsed)) visits")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
