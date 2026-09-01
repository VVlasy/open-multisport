import Shared
import SwiftUI

struct CardScreen: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @State private var previousBrightness: CGFloat?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if model.isCardOnWatch, !model.isDeviceSuperseded {
                        cardOnWatchView
                    } else if let snapshot = model.snapshot,
                              model.code != nil || model.isDeviceSuperseded {
                        PhotoVerificationBanner(snapshot: snapshot)

                        // The slot keeps its height whatever fills it, so
                        // withdrawing the code does not drag the card details
                        // up the screen.
                        Group {
                            if model.isDeviceSuperseded {
                                supersededPanel
                            } else if let code = model.code {
                                CheckInCodeView(code: code, maxHeight: Self.codeSlotHeight)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: Self.codeSlotHeight)

                        // Same again for the line under it.
                        Group {
                            if model.isDeviceSuperseded {
                                supersededLabel
                            } else if let code = model.code {
                                CountdownLabel(
                                    code: code,
                                    refreshesEverySecond: model.isLiveCode
                                )
                            }
                        }

                        CardSummary(snapshot: snapshot, providerId: model.client.providerId)

                        if let usage = snapshot.usage {
                            UsageRow(usage: usage)
                        }
                    } else {
                        ContentUnavailableView(
                            "No card yet",
                            systemImage: "creditcard",
                            description: Text("Pull to refresh once you are signed in.")
                        )
                    }

                    StatusFooter(status: model.status, lastUpdated: model.lastUpdated)
                }
                .padding()
            }
            .navigationTitle("Check in")
            .refreshable { await model.load(forceRefresh: true) }
            .onAppear(perform: raiseBrightness)
            .onDisappear(perform: restoreBrightness)
        }
    }

    /// How much room the check-in code takes. Whatever stands in for it uses
    /// the same, so switching between them moves nothing else on the screen.
    private static let codeSlotHeight: CGFloat = 260

    /// Shown on the phone for the same reason the watch shows its removal
    /// notice: the pair shares one registration, and the card now lives
    /// somewhere else.
    private var supersededPanel: some View {
        VStack(spacing: 12) {
            Image(systemName: "iphone.badge.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(.red)
            Text("Card moved to another device")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Your card was activated somewhere else, so this iPhone and your Apple Watch have both stopped showing the code.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Check again") {
                Task { await model.load(forceRefresh: true) }
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: Self.codeSlotHeight)
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Sits where the countdown does, so that line does not vanish either.
    private var supersededLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
            Text("Activate the card on this iPhone again, or sign out in Settings")
        }
        .font(.footnote)
        .foregroundStyle(.red)
        .multilineTextAlignment(.center)
    }

    @ViewBuilder
    private var cardOnWatchView: some View {
        VStack(spacing: 16) {
            // Deliberately `isWatchPresent`, not `isWatchReachable`: the latter
            // is only true while the watch app is frontmost, so it goes false
            // seconds after you lower your wrist to look at the phone.
            if connectivity.isWatchPresent {
                // The code first and full size, then the custody note small
                // underneath it - the code is what the screen is for.
                if let code = model.code {
                    CheckInCodeView(code: code, maxHeight: Self.codeSlotHeight)
                        .frame(maxWidth: .infinity, minHeight: Self.codeSlotHeight)

                    Label(
                        connectivity.isWatchReachable
                            ? "On your Apple Watch · connected"
                            : "On your Apple Watch · nearby",
                        systemImage: "applewatch"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    CountdownLabel(code: code, refreshesEverySecond: model.isLiveCode)
                }
            } else {
                Image(systemName: "applewatch")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.accentColor)
                Text("Card is on your Apple Watch")
                    .font(.headline)
                Label(watchAbsenceTitle, systemImage: "wifi.slash")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                Text("The QR code is only shown here once your watch has checked in. Your watch can still show the code on its own, with or without the phone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let snapshot = model.snapshot {
                CardSummary(snapshot: snapshot, providerId: model.client.providerId)
            }
        }
        .padding(.top, 20)
    }

    /// Says which of the three ways the watch can be absent this actually is,
    /// rather than lumping them all into "not connected".
    private var watchAbsenceTitle: String {
        if !connectivity.isWatchPaired { return "No watch paired" }
        if !connectivity.isWatchAppInstalled { return "Watch app not installed" }
        if let seen = connectivity.lastWatchContactAt {
            return "Watch last seen \(seen.formatted(.relative(presentation: .named)))"
        }
        return "Waiting for the watch to check in"
    }

    /// A dim screen is the most common reason a reader will not scan.
    private func raiseBrightness() {
        previousBrightness = UIScreen.main.brightness
        UIScreen.main.brightness = 1.0
    }

    private func restoreBrightness() {
        if let previousBrightness {
            UIScreen.main.brightness = previousBrightness
        }
    }
}

struct CountdownLabel: View {
    let code: RenderedCode
    /// True for a code the device re-derives every second. Counting down from
    /// one over and over says nothing, so the label says what is happening.
    var refreshesEverySecond = false

    var body: some View {
        Group {
            if code.isStale {
                label("exclamationmark.triangle", "Expired - refresh to get a new code")
                    .foregroundStyle(.orange)
            } else if refreshesEverySecond {
                label("arrow.triangle.2.circlepath", "Refreshing every \(Int(CardModel.liveCodeInterval)) seconds")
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
            HStack(alignment: .top, spacing: 12) {
                if let urlString = snapshot.card.imageUrl, let url = URL(string: urlString) {
                    CachedRemoteImage(url: url) {
                        // Reads as "a card we have not drawn yet" rather than
                        // as a broken rectangle.
                        ZStack {
                            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                            Image(systemName: "creditcard")
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .frame(width: 76, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                VStack(alignment: .leading, spacing: 5) {
                    if let number = snapshot.card.displayNumber {
                        Text(number)
                            .font(.system(.subheadline, design: .monospaced))
                    }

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

                    if let plan = snapshot.card.planName {
                        Text(plan)
                            .font(.subheadline.weight(.medium))
                    }

                    ForEach(dateInfo, id: \.label) { row in
                        Text("\(row.label) \(row.value)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)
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
                if let stored = AvatarStore.load(for: providerId) {
                    Image(uiImage: stored)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    avatarPlaceholder
                }
            }
        } else if let stored = AvatarStore.load(for: providerId) {
            Image(uiImage: stored)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            avatarPlaceholder
        }
    }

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

    private var dateInfo: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        if let millis = snapshot.card.activatedAtMillis?.int64Value {
            let date = Date(timeIntervalSince1970: Double(millis) / 1000)
            rows.append(("Member since", date.formatted(date: .abbreviated, time: .omitted)))
        }
        if let millis = snapshot.card.validUntilMillis?.int64Value {
            let date = Date(timeIntervalSince1970: Double(millis) / 1000)
            rows.append(("Valid until", date.formatted(date: .abbreviated, time: .omitted)))
        }
        return rows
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
    let lastUpdated: Date?

    var body: some View {
        VStack(spacing: 4) {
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
            if let lastUpdated {
                Text("Updated \(lastUpdated.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }
}
