import Shared
import SwiftUI
import WatchKit

/// The watch's root: the wallet, the way the phone has it.
///
/// With more than one card it is a list, and the default card - chosen on the
/// phone - is pushed on top of it at launch, so the wrist still opens straight
/// on a code and the back arrow leads to the others. With one card there is
/// no list to go back to, and that card fills the screen on its own.
struct WatchWalletScreen: View {
    @EnvironmentObject private var model: WatchCardModel
    @Environment(\.appTheme) private var appTheme
    @State private var path: [String] = []
    /// The default is opened once per launch, not every time the list shows:
    /// backing out to the list has to stay at the list.
    @State private var didOpenDefault = false

    private var cardCount: Int { model.entryIds.count }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if cardCount > 1 {
                    list
                } else if let only = model.localCards.first, !model.hasMembership {
                    WatchLocalCardScreen(card: only)
                } else {
                    WatchCardScreen()
                }
            }
            .navigationDestination(for: String.self) { id in
                Group {
                    if id == model.accountType.id {
                        WatchCardScreen()
                    } else if let card = model.localCards.first(where: { $0.id == id }) {
                        WatchLocalCardScreen(card: card)
                    }
                }
                .modifier(MultisportWatchChrome(enabled: appTheme == .multisport))
            }
            .modifier(MultisportWatchChrome(enabled: appTheme == .multisport))
        }
        .onAppear(perform: openDefaultIfNeeded)
        // The wallet can arrive after the first frame - a fresh install, or a
        // phone that answers a moment late - so the default is opened when the
        // list first has something to open.
        .onChange(of: cardCount) { _, _ in openDefaultIfNeeded() }
        // A card deleted on the phone while it is open here goes with it.
        .onChange(of: model.localCards.map(\.id)) { _, ids in
            path.removeAll { $0 != model.accountType.id && !ids.contains($0) }
        }
        .onChange(of: model.hasMembership) { _, has in
            if !has { path.removeAll { $0 == model.accountType.id } }
        }
    }

    private func openDefaultIfNeeded() {
        guard !didOpenDefault, cardCount > 1, let id = model.resolvedDefaultCard else { return }
        didOpenDefault = true
        path = [id]
    }

    private var list: some View {
        List {
            if model.hasMembership {
                NavigationLink(value: model.accountType.id) {
                    row(title: model.accountType.name,
                        subtitle: model.holderName) {
                        if let art = model.cardArt {
                            Image(uiImage: art).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            swatch(Color.accentColor, symbol: model.accountType.symbol)
                        }
                    }
                }
            }
            ForEach(model.localCards, id: \.id) { card in
                NavigationLink(value: card.id) {
                    row(title: card.name, subtitle: card.note.isEmpty ? nil : card.note) {
                        swatch(WatchWalletColour.colour(card.colorHex),
                               symbol: CodeRenderer.isLinear(card.symbology.name) ? "barcode" : "qrcode")
                    }
                }
            }
        }
        .navigationTitle("Cards")
    }

    private func row<Thumb: View>(title: String, subtitle: String?, @ViewBuilder thumb: () -> Thumb) -> some View {
        HStack(spacing: 8) {
            thumb()
                .frame(width: 36, height: 23)
                .clipShape(RoundedRectangle(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func swatch(_ colour: Color, symbol: String) -> some View {
        ZStack {
            colour
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

/// One of the person's own cards on the wrist: its name, and its code as
/// large as the screen will take. A fixed code, so there is nothing that
/// counts down and nothing to refresh.
struct WatchLocalCardScreen: View {
    let card: LocalCard

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(card.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                CheckInCodeView(code: card.render(), maxHeight: 150)
                if !card.note.isEmpty {
                    Text(card.note)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 2)
        }
        .topEdgeFadeWhenScrolled()
    }
}

/// A card's tile colour from its `RRGGBB`. The phone has its own in the
/// wallet screen; the watch does not compile that file.
enum WatchWalletColour {
    static func colour(_ hex: String) -> Color {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return .gray }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// The provider's card: the check-in code, on the wrist, in one tap.
struct WatchCardScreen: View {
    @EnvironmentObject private var model: WatchCardModel
    @Environment(\.appTheme) private var appTheme

    /// Anchors for the two things worth jumping between.
    private enum Anchor: Hashable { case top, code, profile }

    @State private var showUnavailableSheet = false

    /// The height of the navigation bar's strip, in the units the content is
    /// pulled up through it by - see `scrollingCard`.
    private static let topRowFontSize: CGFloat = 13
    private static var topRowHeight: CGFloat { topRowFontSize * 1.25 }

    /// No control of its own up top any more: the refresh happens on every
    /// wake and launch anyway, and the slot by the clock is the back arrow to
    /// the list of cards, which the navigation stack draws.
    var body: some View {
        content
            .sheet(isPresented: $showUnavailableSheet) {
                unavailableSheet
                    .modifier(MultisportWatchChrome(enabled: appTheme == .multisport, sheet: true))
            }
            // A sheet explaining why there is no code must not outlive the reason.
            // A new snapshot clearing a photo hold while it is open would otherwise
            // leave a warning sitting over a perfectly good code.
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
                        // The upper zone goes to the very top, not to the top
                        // of the code: the banner explaining why a code is
                        // withheld lives above it, and stopping short of that
                        // hid the answer to the question the tap was asking.
                        let wantsTop = event.location.y < screenHeight * 2 / 3
                        withAnimation {
                            proxy.scrollTo(
                                wantsTop ? Anchor.top : Anchor.profile,
                                anchor: wantsTop ? .top : .bottom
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
                        if model.canShowCode {
                            // As large as the screen will take. The code is the
                            // reason the app exists, and module size is what
                            // decides whether a reader locks on at arm's length.
                            CheckInCodeView(code: code, maxHeight: 150)
                        } else {
                            blurredCode(code)
                        }
                    }
                    .id(Anchor.code)

                    // No countdown row: it cost the code a line of height
                    // for a number nobody at a desk reads. Only an expired
                    // code says so, because that one does need reading.
                    if model.canShowCode, code.isStale {
                        Label("Expired", systemImage: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(.orange)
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
            // The anchor for a tap up top is the content itself. A zero-height
            // spacer would have done as well, except that a stack with spacing
            // still spaces it - which is a row of empty screen above the code,
            // paid for a view with nothing in it.
            .id(Anchor.top)
        }
        .topEdgeFadeWhenScrolled()
        // The navigation bar reserves a strip whether or not it draws anything
        // in it, and with only a toolbar glyph up there most of that strip is
        // empty. Pulling the content back up through it buys the code real
        // module size, which is what decides whether a reader locks on.
        .padding(.top, -Self.topRowHeight * 1.4)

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
        // Teal, not green, in the MultiSport look: that is what its "Active" chip wears.
        case "ACTIVE": return appTheme == .multisport ? MultisportPalette.teal : .green
        case "SUSPENDED": return .orange
        case "EXPIRED": return .red
        default: return .secondary
        }
    }

    /// Why the code is withheld: signed out, withdrawn by the phone, or a photo
    /// not yet accepted.
    ///
    /// Yellow, not red, for a photo merely waiting: nothing is wrong and
    /// nothing has been taken away. Sits above the code so the reason is read
    /// before the blur is puzzled at.
    private var unavailableBanner: some View {
        Label(model.unavailableTitle,
              systemImage: model.unavailableIsSerious ? "exclamationmark.triangle.fill" : "hourglass")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(model.unavailableIsSerious ? .red : .yellow)
            .multilineTextAlignment(.center)
            .padding(.top, 2)
    }

    /// The card, present but not this watch's to use.
    ///
    /// Blurred past anything a reader could lock onto: whatever withheld it
    /// (a sign-out, a revoke, a photo the desk would query) applies to the
    /// code itself, not just to the words around it.
    private func blurredCode(_ code: RenderedCode) -> some View {
        CheckInCodeView(code: code, maxHeight: 150)
            .blur(radius: 10)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                Image(systemName: model.unavailableIsSerious ? "exclamationmark.triangle.fill" : "hourglass")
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
                Image(systemName: model.unavailableIsSerious ? "exclamationmark.triangle.fill" : "hourglass")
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

/// The MultiSport look on the wrist: the phone's pale ground and ink carried
/// over, since the official app has no watch app to copy. `.secondary` and
/// `.tertiary` derive from the ink, so the greys follow without being named.
/// A light screen costs more on an always-on OLED than the black default
/// does, which is one more reason the default stays as it was.
private struct MultisportWatchChrome: ViewModifier {
    let enabled: Bool
    /// A sheet has no navigation container to paint; its ground is a plain background.
    var sheet = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if !enabled {
            content
        } else if sheet {
            content
                .foregroundStyle(MultisportPalette.text)
                .tint(MultisportPalette.blue)
                .background(MultisportPalette.ground.ignoresSafeArea())
        } else {
            content
                .foregroundStyle(MultisportPalette.text)
                .tint(MultisportPalette.blue)
                .containerBackground(MultisportPalette.ground, for: .navigation)
        }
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

/// The top edge's fade - the system's scroll-edge effect under the toolbar -
/// only once something has scrolled under it. At rest the code sits right up
/// at the top on purpose (see `scrollingCard`), and a fade over a resting
/// code dims the modules a reader needs, for no content behind it.
private struct TopEdgeFadeWhenScrolled: ViewModifier {
    @State private var atTop = true

    func body(content: Content) -> some View {
        if #available(watchOS 26.0, *) {
            content
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top <= 2
                } action: { _, isAtTop in
                    withAnimation(.easeInOut(duration: 0.2)) { atTop = isAtTop }
                }
                .scrollEdgeEffectHidden(atTop, for: .top)
        } else {
            content
        }
    }
}

extension View {
    func topEdgeFadeWhenScrolled() -> some View { modifier(TopEdgeFadeWhenScrolled()) }
}
