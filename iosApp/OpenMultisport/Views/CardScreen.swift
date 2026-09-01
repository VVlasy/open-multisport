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
                    if model.isCardOnWatch {
                        cardOnWatchView
                    } else if let code = model.code, let snapshot = model.snapshot {
                        PhotoVerificationBanner(snapshot: snapshot)

                        CheckInCodeView(code: code, maxHeight: 260)
                            .frame(maxWidth: .infinity)

                        CountdownLabel(code: code, refreshesEverySecond: model.codeRefreshesEverySecond)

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

    @ViewBuilder
    private var cardOnWatchView: some View {
        VStack(spacing: 16) {
            Image(systemName: "applewatch")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)
            Text("Card is on your Apple Watch")
                .font(.headline)
            if connectivity.isWatchReachable {
                Label("Watch connected", systemImage: "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.green)

                if let code = model.code {
                    CheckInCodeView(code: code, maxHeight: 200)
                        .frame(maxWidth: .infinity)
                    CountdownLabel(code: code, refreshesEverySecond: model.codeRefreshesEverySecond)
                }
            } else {
                Label("Watch not connected", systemImage: "wifi.slash")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                Text("The QR code is only shown here when your watch is connected. Your watch can still show the code independently.")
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
                label("arrow.triangle.2.circlepath", "Refreshing every second")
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                // User photo: API photo URL > local avatar > placeholder
                if let urlString = snapshot.card.photoUrl, let url = URL(string: urlString) {
                    AsyncImage(url: url) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        avatarPlaceholder
                    }
                    .frame(width: 56, height: 56)
                    .clipShape(Circle())
                } else if let avatar = AvatarStore.load(for: providerId) {
                    Image(uiImage: avatar)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 56, height: 56)
                        .clipShape(Circle())
                } else {
                    avatarPlaceholder
                }

                VStack(alignment: .leading, spacing: 2) {
                    if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                        Text(name).font(.headline)
                    }
                    if let number = snapshot.card.displayNumber {
                        Text(number).font(.system(.subheadline, design: .monospaced))
                    }
                }
            }

            // Card artwork
            if let urlString = snapshot.card.imageUrl, let url = URL(string: urlString) {
                AsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fit)
                } placeholder: {
                    EmptyView()
                }
                .frame(maxHeight: 100)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                Text(snapshot.card.status.name.capitalized)
                    .font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(statusColor.opacity(0.18))
                    .foregroundStyle(statusColor)
                    .clipShape(Capsule())
                if let plan = snapshot.card.planName {
                    Text(plan).font(.caption).foregroundStyle(.secondary)
                }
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

            // Date info
            let dateRows = dateInfo
            if !dateRows.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(dateRows, id: \.label) { row in
                        LabeledContent(row.label, value: row.value)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var avatarPlaceholder: some View {
        Image(systemName: "person.crop.circle.fill")
            .resizable()
            .frame(width: 56, height: 56)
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
                bannerView(
                    icon: "person.crop.circle.badge.checkmark",
                    text: "Photo verified",
                    color: .green
                )
                .onTapGesture { showPhotoChange = true }
                .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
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
