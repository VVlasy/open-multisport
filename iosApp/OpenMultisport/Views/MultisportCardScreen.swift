import PhotosUI
import Shared
import SwiftUI

// A card's page wears its service's colours: each account card type may draw
// its own body for `CardScreen`, which keeps the state, the sheets, the
// brightness and the bar. This is MultiSport's.

/// MultiSport's colours for its card page: the blue ground the service's own
/// code page stands on, and the lighter panels laid over it.
enum MultisportBrand {
    static let blue = Color(red: 0x39 / 255, green: 0x42 / 255, blue: 0xAA / 255)
    /// A panel on the blue: the same blue, a step lighter.
    static let panel = Color.white.opacity(0.16)
    static let textSecondary = Color.white.opacity(0.72)
}

/// What MultiSport's page stands on: its blue, edge to edge, with three thin
/// arcs of large circles across it, the way the service's own pictures have
/// them. The arcs are fixed to the screen, not to the page: they stay put
/// while the page scrolls over them.
struct MultisportGround: View {
    /// Each arc: where its circle's centre is and how wide the circle is, in
    /// screen widths and heights, and how strongly it is drawn.
    private static let arcs: [(x: CGFloat, y: CGFloat, diameter: CGFloat, opacity: Double)] = [
        (1.15, 0.16, 1.7, 0.22),
        (-0.22, 0.66, 1.35, 0.18),
        (0.85, 1.22, 2.2, 0.16),
    ]

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, height = geometry.size.height
            ZStack {
                MultisportBrand.blue
                ForEach(Array(Self.arcs.enumerated()), id: \.offset) { _, arc in
                    Circle()
                        .stroke(.white.opacity(arc.opacity), lineWidth: 2)
                        .frame(width: width * arc.diameter, height: width * arc.diameter)
                        .position(x: width * arc.x, y: height * arc.y)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// MultiSport's card page: the member's photo and name at the top, then one
/// panel holding the card - its artwork and plan - over the code on a white
/// square, and the card number on a strip of its own underneath. All of it
/// on the service's blue.
///
/// The photo and the name come first because that is the order they are used
/// in at a desk: the face is matched to the person, then the code is read.
struct MultisportCardBody: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    let onSetUp: () -> Void

    @State private var showPhotoChange = false
    @State private var rejectedAvatarItem: PhotosPickerItem?
    /// The phone's own appearance, for what is presented over the page.
    @Environment(\.colorScheme) private var systemScheme

    /// How tall the code may be. Whatever stands in for it takes the same
    /// room, so the page does not jump between states.
    private static let codeHeight: CGFloat = 270

    var body: some View {
        VStack(spacing: 14) {
            if let snapshot = model.snapshot, model.code != nil || model.needsCardSetup {
                if showsCardDetails {
                    holder(snapshot)
                }
                cardPanel(snapshot)
                if showsCardDetails {
                    numberStrip(snapshot)
                    if let usage = snapshot.usage {
                        usageStrip(usage)
                    }
                    if let dates = dates(snapshot) {
                        Text(dates)
                            .font(.caption)
                            .foregroundStyle(MultisportBrand.textSecondary)
                            .multilineTextAlignment(.center)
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
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 24)
        // The page is light on blue whatever the phone's own appearance:
        // everything on it that asks for "primary" or "secondary" gets the
        // light-on-dark answer.
        .environment(\.colorScheme, .dark)
        // Presented from outside that override, and handed the phone's own
        // appearance back: a sheet is not part of the blue page.
        .sheet(isPresented: $showPhotoChange) {
            PhotoChangeScreen().environment(\.colorScheme, systemScheme)
        }
    }

    /// The details belong on screen whenever a card exists - including when it
    /// is registered to another phone. They are withheld only when the card is
    /// registered nowhere yet, where there would be nothing to show.
    private var showsCardDetails: Bool {
        !model.needsCardSetup || model.isRegisteredElsewhere
    }

    // MARK: - Holder

    private func holder(_ snapshot: CardSnapshot) -> some View {
        let notice = photoNotice(snapshot)
        return VStack(spacing: 10) {
            MultisportPortrait(snapshot: snapshot, providerId: model.client.providerId)
            if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                Text(name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            if let notice {
                VStack(spacing: 2) {
                    Text(notice.text)
                        .font(.subheadline.weight(.semibold))
                    Text(notice.detail)
                        .font(.caption)
                        .opacity(0.9)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(notice.onColor)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(notice.color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onTapGesture { if notice.opensPhotoChange { showPhotoChange = true } }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Nothing for a verified photo: that is the normal case. The words are
    /// the ones the other card page uses for the same states.
    private func photoNotice(_ snapshot: CardSnapshot) -> (text: String, detail: String, color: Color, onColor: Color, opensPhotoChange: Bool)? {
        switch snapshot.photoVerificationStatus?.name {
        case "UNVERIFIED", "REVERIFICATION":
            return (
                L("Photo verification required"),
                L("Show your ID on your first visit with the virtual card"),
                MultisportPalette.amber,
                .black,
                false
            )
        case "REJECTED":
            return (
                L("Identity check was rejected"),
                L("Update your photo, then bring your ID to your next visit"),
                MultisportPalette.red,
                .white,
                CoreEnvironment.loginDeviceMode != "copy"
            )
        default:
            return nil
        }
    }

    // MARK: - Card and code

    /// The card - artwork, plan, state - as the head of the panel, and the
    /// code on its white square as the rest of it.
    private func cardPanel(_ snapshot: CardSnapshot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                MultisportCardThumbnail(snapshot: snapshot)
                    // Where the wallet's card flies to when it opens.
                    .cardAnchor(cornerRadius: MultisportCardThumbnail.cornerRadius)
                if let plan = snapshot.card.planName {
                    Text(plan)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                if snapshot.card.isVirtualOnly?.boolValue == true {
                    chip(L("Virtual"), fill: .white.opacity(0.2), text: .white)
                }
                statusChip(snapshot)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            codeSlot
                .frame(maxWidth: .infinity, minHeight: Self.codeHeight)
                .padding(18)
                .background(.white, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                // The square is white whatever the page around it is.
                .environment(\.colorScheme, .light)
        }
        .background(MultisportBrand.panel, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    @ViewBuilder
    private var codeSlot: some View {
        // Registered elsewhere is checked first: there is a code, it just is
        // not this device's to use, so it is shown blurred rather than
        // replaced. An undismissable sheet explains it.
        if model.isRegisteredElsewhere, let code = model.code {
            blurred(code)
        } else if model.needsCardSetup {
            setupInvitation
        } else if model.isPhotoRejected, let code = model.code {
            blurred(code).overlay { rejectedNotice }
        } else if let code = model.code {
            CheckInCodeView(code: code, maxHeight: Self.codeHeight)
        }
    }

    private func blurred(_ code: RenderedCode) -> some View {
        CheckInCodeView(code: code, maxHeight: Self.codeHeight)
            .blur(radius: 14)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// The normal state for anyone on a new phone, not a fault: one calm
    /// invitation, one way forward.
    private var setupInvitation: some View {
        VStack(spacing: 12) {
            Image(systemName: "creditcard")
                .font(.system(size: 44))
                .foregroundStyle(MultisportBrand.blue)
            Text("Set up virtual card on this device")
                .font(.headline)
                .multilineTextAlignment(.center)
            (model.isRegisteredElsewhere
                 ? Text("Your card is active on another device. Setting it up here moves it to this iPhone.")
                 : Text("Confirm your phone number to activate the card on this iPhone."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Set up on this iPhone", action: onSetUp)
                .buttonStyle(.borderedProminent)
                .tint(MultisportBrand.blue)
        }
    }

    /// Over the blurred code: why a reader would turn it away, and the way out.
    private var rejectedNotice: some View {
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
                    // Copy mode never calls SubmitPhotoChange - see LocalAvatar.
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
            .tint(MultisportBrand.blue)
            .padding(.top, 2)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func statusChip(_ snapshot: CardSnapshot) -> some View {
        let label = L(String.LocalizationValue(snapshot.card.status.name.capitalized))
        switch snapshot.card.status.name {
        case "ACTIVE": return chip(label, fill: .white.opacity(0.2), text: .white)
        case "SUSPENDED": return chip(label, fill: MultisportPalette.amber, text: .black)
        case "EXPIRED": return chip(label, fill: MultisportPalette.red, text: .white)
        default: return chip(label, fill: .white.opacity(0.2), text: .white)
        }
    }

    private func chip(_ label: String, fill: Color, text: Color) -> some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(text)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(fill, in: Capsule())
    }

    // MARK: - Number, usage, dates

    /// What the code is doing on the left - counting down, waiting to be set
    /// up - and the card's number on the right, large enough to read out.
    private func numberStrip(_ snapshot: CardSnapshot) -> some View {
        HStack(spacing: 12) {
            codeLine
                .foregroundStyle(MultisportBrand.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let number = snapshot.card.displayNumber {
                Text(number)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(MultisportBrand.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private var codeLine: some View {
        if model.needsCardSetup {
            (model.isRegisteredElsewhere
                 ? Text("Active on another device")
                 : Text("No code yet - the card is not active on any device"))
                .font(.footnote)
        } else if model.isPhotoRejected {
            // Nothing: the blur says the code is not usable.
            EmptyView()
        } else if let code = model.code, !(model.isLiveCode && !code.isStale) {
            CountdownLabel(code: code, refreshesEverySecond: model.isLiveCode, nextRefreshAt: model.nextCodeRefreshAt)
        } else {
            // A live code says nothing about itself - it just keeps turning -
            // so the strip names what stands on its other end.
            Text("Card number")
                .font(.footnote)
        }
    }

    private func usageStrip(_ usage: UsageSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("This period").font(.subheadline.weight(.semibold))
                Spacer()
                if let allowed = usage.visitsAllowed?.intValue {
                    Text("\(String(usage.visitsUsed)) of \(String(allowed))")
                } else {
                    Text("\(Int(usage.visitsUsed)) visits")
                }
            }
            if let allowed = usage.visitsAllowed?.intValue, allowed > 0 {
                ProgressView(value: Double(usage.visitsUsed), total: Double(allowed))
                    .tint(.white)
            }
        }
        .font(.footnote)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(MultisportBrand.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// "Member since" and "Valid until", on one line under everything.
    private func dates(_ snapshot: CardSnapshot) -> String? {
        var parts: [String] = []
        if let millis = snapshot.card.activatedAtMillis?.int64Value {
            parts.append(L("Member since \(Self.date(millis))"))
        }
        if let millis = snapshot.card.validUntilMillis?.int64Value {
            parts.append(L("Valid until \(Self.date(millis))"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func date(_ millis: Int64) -> String {
        Date(timeIntervalSince1970: Double(millis) / 1000)
            .formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Localization.locale))
    }
}

/// The member's photo, a large rounded square, with what reception thinks of
/// it: a ring while the identity is still being checked or was turned down,
/// a small tick once it is verified.
struct MultisportPortrait: View {
    let snapshot: CardSnapshot
    var providerId: String = ""

    private static let side: CGFloat = 128
    private static let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)

    var body: some View {
        avatar
            .frame(width: Self.side, height: Self.side)
            .clipShape(Self.shape)
            .overlay {
                if let ring { Self.shape.strokeBorder(ring, lineWidth: 4) }
            }
            .overlay(alignment: .bottomTrailing) {
                if snapshot.photoVerificationStatus?.name == "VERIFIED" {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 28))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .background(MultisportBrand.blue, in: Circle())
                        .offset(x: 6, y: 6)
                }
            }
    }

    private var ring: Color? {
        switch snapshot.photoVerificationStatus?.name {
        case "UNVERIFIED", "REVERIFICATION": return MultisportPalette.amber
        case "REJECTED": return MultisportPalette.red
        default: return nil
        }
    }

    /// The server's photo first, then the locally chosen one, then a stand-in.
    @ViewBuilder
    private var avatar: some View {
        if let urlString = snapshot.card.photoUrl, let url = URL(string: urlString) {
            CachedRemoteImage(url: url, contentMode: .fill) { storedOrPlaceholder }
        } else {
            storedOrPlaceholder
        }
    }

    @ViewBuilder
    private var storedOrPlaceholder: some View {
        if let stored = AvatarStore.load(for: providerId, account: snapshot.member?.id ?? snapshot.card.id) {
            Image(uiImage: stored)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                MultisportBrand.panel
                Image(systemName: "person.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

/// The card's artwork, small, at the head of the panel.
struct MultisportCardThumbnail: View {
    let snapshot: CardSnapshot
    static let cornerRadius: CGFloat = 6

    var body: some View {
        Group {
            if let urlString = snapshot.card.imageUrl, let url = URL(string: urlString) {
                CachedRemoteImage(url: url, contentMode: .fill) { placeholder }
            } else if let artAsset = CardTypes.account.artAsset {
                Image(artAsset).resizable().scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: 66, height: 42)
        // Continuous, like the flying card that lands on it.
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.2)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "creditcard.fill")
                .font(.system(size: 16))
                .foregroundStyle(.white.opacity(0.85))
        }
    }
}
