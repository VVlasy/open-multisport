import PhotosUI
import Shared
import SwiftUI

/// The card screen the way the official MultiSport app lays it out.
///
/// Reconstructed from the official app's store screenshots, pending its
/// decompiled page definitions: the page name centred in a white bar, a
/// "drag to refresh" hint, the card artwork large across the page, one dark
/// pill that opens the QR on a page of its own, then the holder on a white
/// card - name, plan, a teal "Active" chip, the photo with its "Verified"
/// badge - and the card's facts as icon rows below. `CardScreen` owns the
/// state, the sheets and the navigation bar; this is only the body.
struct MultisportCardBody: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    let onReturnToPhone: () -> Void
    let onSetUp: () -> Void

    @State private var showCodePage = false
    @State private var showPhotoChange = false
    @State private var rejectedAvatarItem: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
                Text("Drag to refresh")
                    .font(.caption2)
            }
            .foregroundStyle(MultisportPalette.textTertiary)
            .padding(.top, 6)

            if let snapshot = model.snapshot {
                MultisportCardArt(snapshot: snapshot)
                action(for: snapshot)
                if showsCardDetails {
                    MultisportProfileCard(snapshot: snapshot, providerId: model.client.providerId, onChangePhoto: { showPhotoChange = true })
                    MultisportFactsCard(snapshot: snapshot)
                }
            } else {
                MultisportCard {
                    ContentUnavailableView(
                        "No card yet",
                        systemImage: "creditcard",
                        description: Text("Pull to refresh once you are signed in.")
                    )
                }
            }

            StatusFooter(status: model.status)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
        .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
        .fullScreenCover(isPresented: $showCodePage) { MultisportCodePage() }
        // The page must not outlive the code it shows: a hand-off or a
        // rejected photo while it is open takes the code away.
        .onChange(of: canOpenCode) { _, can in
            if !can { showCodePage = false }
        }
    }

    /// The one filled control on the page, and what it does follows the card's
    /// state the way the code slot does in the other look.
    @ViewBuilder
    private func action(for snapshot: CardSnapshot) -> some View {
        if model.isCardOnWatch, !model.needsCardSetup {
            MultisportPill(title: L("Card is on your Apple Watch"), systemImage: "applewatch", enabled: false) {}
            MultisportPill(title: L("Return to iPhone"), systemImage: "iphone", filled: false, action: onReturnToPhone)
            if let seen = connectivity.lastWatchContactAt {
                Text("Watch last checked in \(seen.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(MultisportPalette.textSecondary)
                    .frame(maxWidth: .infinity)
            }
        } else if model.isRegisteredElsewhere {
            // An undismissable sheet sits over this state; the button under it
            // only holds the page's shape.
            MultisportPill(title: L("Set up on this iPhone"), enabled: false) {}
        } else if model.needsCardSetup {
            MultisportPill(title: L("Set up on this iPhone"), action: onSetUp)
        } else if model.isPhotoRejected {
            MultisportPill(title: L("Generate QR code"), systemImage: "qrcode", enabled: false) {}
            rejectedNotice
        } else if model.code != nil {
            MultisportPill(title: L("Generate QR code"), systemImage: "qrcode") { showCodePage = true }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 52)
        }
    }

    private var canOpenCode: Bool {
        model.code != nil && !model.isPhotoRejected && !model.isRegisteredElsewhere && !model.isCardOnWatch
    }

    private var showsCardDetails: Bool {
        !model.needsCardSetup || model.isRegisteredElsewhere
    }

    /// The rejected photo, explained under the dead button, with the way out.
    private var rejectedNotice: some View {
        MultisportCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Identity check rejected")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MultisportPalette.red)
                Text("A reader will turn this code away until your card has a new photo.")
                    .font(.footnote)
                    .foregroundStyle(MultisportPalette.textSecondary)
                if CoreEnvironment.loginDeviceMode == "copy" {
                    // Copy mode never calls SubmitPhotoChange - see LocalAvatar.
                    PhotosPicker(selection: $rejectedAvatarItem, matching: .images) {
                        Text("Change photo").font(.subheadline.weight(.semibold))
                    }
                    .onChange(of: rejectedAvatarItem) { _, item in
                        Task { _ = await LocalAvatar.apply(item, model: model, connectivity: connectivity) }
                    }
                } else {
                    Button { showPhotoChange = true } label: {
                        Text("Change photo").font(.subheadline.weight(.semibold))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A white, rounded card on the pale ground - the one container the official app uses.
struct MultisportCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(MultisportPalette.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(MultisportPalette.hairline, lineWidth: 1))
    }
}

/// The dark pill. Filled in near-black with white text for the page's one
/// action; outlined for a secondary one; greyed when it cannot be pressed.
struct MultisportPill: View {
    let title: String
    var systemImage: String? = nil
    var filled = true
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(background, in: Capsule())
            .overlay {
                if !filled, enabled {
                    Capsule().strokeBorder(MultisportPalette.ink, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var background: Color {
        if !enabled { return MultisportPalette.hairline }
        return filled ? MultisportPalette.ink : .clear
    }

    private var foreground: Color {
        if !enabled { return MultisportPalette.textTertiary }
        return filled ? .white : MultisportPalette.text
    }
}

/// The artwork, card-shaped and as wide as the page. A ring says the identity
/// is still being checked - amber while a photo waits for reception, red once
/// it has been turned down - the way the official app frames an unverified card.
struct MultisportCardArt: View {
    let snapshot: CardSnapshot

    var body: some View {
        Group {
            if let urlString = snapshot.card.imageUrl, let url = URL(string: urlString) {
                CachedRemoteImage(url: url, contentMode: .fill) { placeholder }
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1.586, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay {
            if let ring {
                RoundedRectangle(cornerRadius: 16).strokeBorder(ring, lineWidth: 3)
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

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [MultisportPalette.blue, Color(red: 0.11, green: 0.25, blue: 0.56)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "creditcard")
                .font(.system(size: 40))
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}

/// The holder. Name and plan on the left with the state chip under them; the
/// photo on the right wearing a badge that says what reception thinks of it.
struct MultisportProfileCard: View {
    let snapshot: CardSnapshot
    var providerId: String = ""
    let onChangePhoto: () -> Void

    var body: some View {
        MultisportCard {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                        Text(name)
                            .font(.headline.bold())
                            .foregroundStyle(MultisportPalette.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let plan = snapshot.card.planName {
                        Text(plan)
                            .font(.subheadline)
                            .foregroundStyle(MultisportPalette.textSecondary)
                    }
                    HStack(spacing: 6) {
                        MultisportChip(text: L(String.LocalizationValue(snapshot.card.status.name.capitalized)), color: statusColor)
                        if snapshot.card.isVirtualOnly?.boolValue == true {
                            MultisportChip(text: L("Virtual"), color: MultisportPalette.blue)
                        }
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    photo
                    if let badge {
                        Text(badge.label)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(badge.color)
                    }
                }
            }
        }
    }

    private var photo: some View {
        avatar
            .frame(width: 72, height: 72)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(MultisportPalette.hairline, lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge.symbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(badge.color, in: Circle())
                        .overlay(Circle().strokeBorder(MultisportPalette.card, lineWidth: 2))
                }
            }
            .contentShape(Circle())
            .onTapGesture { if photoOpensChange { onChangePhoto() } }
    }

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
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .aspectRatio(contentMode: .fill)
                .foregroundStyle(MultisportPalette.textTertiary)
        }
    }

    private var badge: (symbol: String, color: Color, label: String)? {
        switch snapshot.photoVerificationStatus?.name {
        case "VERIFIED": return ("checkmark", MultisportPalette.teal, L("Verified"))
        case "UNVERIFIED", "REVERIFICATION": return ("hourglass", MultisportPalette.amber, L("Pending verification"))
        case "REJECTED": return ("xmark", MultisportPalette.red, L("Identity check was rejected"))
        default: return nil
        }
    }

    /// In copy mode the tap would open the wizard, and the wizard is the thing
    /// copy mode exists to avoid; the notice under the button carries the local
    /// change instead.
    private var photoOpensChange: Bool {
        snapshot.photoVerificationStatus?.name == "REJECTED" && CoreEnvironment.loginDeviceMode != "copy"
    }

    private var statusColor: Color {
        switch snapshot.card.status.name {
        case "ACTIVE": return MultisportPalette.teal
        case "SUSPENDED": return MultisportPalette.amber
        case "EXPIRED": return MultisportPalette.red
        default: return MultisportPalette.textSecondary
        }
    }
}

/// The teal "Active" chip, and its siblings.
struct MultisportChip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// The card's facts, one icon row each, the way the official app lists them under the holder.
struct MultisportFactsCard: View {
    let snapshot: CardSnapshot

    private struct Fact: Identifiable {
        let symbol: String
        let label: String
        let value: String
        let monospaced: Bool
        var id: String { label }
    }

    var body: some View {
        if !facts.isEmpty {
            MultisportCard {
                VStack(spacing: 0) {
                    ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                        if index > 0 {
                            Divider().overlay(MultisportPalette.hairline).padding(.vertical, 10)
                        }
                        HStack(spacing: 14) {
                            Image(systemName: fact.symbol)
                                .font(.system(size: 16))
                                .foregroundStyle(MultisportPalette.blue)
                                .frame(width: 36, height: 36)
                                .background(MultisportPalette.blueSoft, in: RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(fact.label)
                                    .font(.caption)
                                    .foregroundStyle(MultisportPalette.textSecondary)
                                Text(fact.value)
                                    .font(fact.monospaced ? .system(.subheadline, design: .monospaced).weight(.medium) : .subheadline.weight(.medium))
                                    .foregroundStyle(MultisportPalette.text)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    private var facts: [Fact] {
        var rows: [Fact] = []
        if let number = snapshot.card.displayNumber {
            rows.append(Fact(symbol: "creditcard", label: L("Card number"), value: number, monospaced: true))
        }
        if let millis = snapshot.card.activatedAtMillis?.int64Value {
            rows.append(Fact(symbol: "calendar.badge.checkmark", label: L("Active since"), value: Self.date(millis), monospaced: false))
        }
        if let millis = snapshot.card.validUntilMillis?.int64Value {
            rows.append(Fact(symbol: "calendar", label: L("Valid until"), value: Self.date(millis), monospaced: false))
        }
        if let usage = snapshot.usage {
            let value: String
            if let allowed = usage.visitsAllowed?.intValue {
                value = L("\(String(usage.visitsUsed)) of \(String(allowed))")
            } else {
                value = L("\(Int(usage.visitsUsed)) visits")
            }
            rows.append(Fact(symbol: "figure.run", label: L("Visits this period"), value: value, monospaced: false))
        }
        return rows
    }

    private static func date(_ millis: Int64) -> String {
        Date(timeIntervalSince1970: Double(millis) / 1000)
            .formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Localization.locale))
    }
}

/// The QR on a page of its own, as the official app shows it: a white page,
/// the code large in the middle, the countdown under it and the holder's
/// name and number so the desk can match the face to the card.
struct MultisportCodePage: View {
    @EnvironmentObject private var model: CardModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("cardFullBrightness") private var cardFullBrightness = true
    @State private var previousBrightness: CGFloat?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let code = model.code {
                        CheckInCodeView(code: code, maxHeight: 340)
                            .padding(.top, 24)
                        CountdownLabel(code: code, refreshesEverySecond: model.isLiveCode, nextRefreshAt: model.nextCodeRefreshAt)
                    }
                    if let snapshot = model.snapshot {
                        if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                            Text(name)
                                .font(.headline.bold())
                                .foregroundStyle(MultisportPalette.text)
                                .multilineTextAlignment(.center)
                                .padding(.top, 8)
                        }
                        if let number = snapshot.card.displayNumber {
                            Text(number)
                                .font(.system(.subheadline, design: .monospaced))
                                .foregroundStyle(MultisportPalette.textSecondary)
                        }
                    }
                    MultisportPill(title: L("Done")) { dismiss() }
                        .padding(.top, 16)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .background(MultisportPalette.card)
            .navigationTitle(L("QR code"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(MultisportPalette.card, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.backward")
                            .foregroundStyle(MultisportPalette.text)
                    }
                }
            }
        }
        .preferredColorScheme(.light)
        // The same brightness rule as the card screen: it is a reader's page.
        .onAppear {
            guard cardFullBrightness else { return }
            previousBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1.0
        }
        .onDisappear {
            guard let previousBrightness else { return }
            UIScreen.main.brightness = previousBrightness
            self.previousBrightness = nil
        }
    }
}
