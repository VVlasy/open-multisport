import Shared
import SwiftUI

// Max Fitness's card page - see MultisportCardScreen for how a card type
// draws its own body for `CardScreen`.

/// Max Fitness's colours for its card page: black, the gold of its mark, and
/// the white sheet the code stands on.
enum MaxFitnessBrand {
    static let black = Color.black
    static let gold = Color(red: 0xD8 / 255, green: 0xB1 / 255, blue: 0x60 / 255)
    /// The same gold, deepened enough to read as text on the white sheet:
    /// the mark's own gold is too pale there.
    static let goldOnLight = Color(red: 0xA6 / 255, green: 0x7C / 255, blue: 0x2B / 255)
    /// Where the service sells its gym passes.
    static let purchasePage = URL(string: "https://www.maxfitness.cz/en/purchase")!

    /// What the page stands on: black above and white below, so the sheet
    /// that rises from the bottom runs on under the tab bar and past the end
    /// of the scroll, the way a sheet does.
    static var ground: some View {
        VStack(spacing: 0) {
            Color.black
            Color.white
        }
        .ignoresSafeArea()
    }
}

/// Max Fitness's card page: the mark on black, the member's name under it,
/// and a white sheet standing on the bottom of the page with the entry code.
/// The member's number is not on the page - it is in the card's settings.
struct MaxFitnessCardBody: View {
    @EnvironmentObject private var model: CardModel

    private static let codeHeight: CGFloat = 280

    /// How tall the page's window is, so the sheet can stand on its bottom
    /// edge however much black that leaves above it.
    @State private var viewport: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            mark
            Spacer(minLength: 0)
            holder
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
            sheet
        }
        .frame(minHeight: viewport)
        .background {
            // Reads the window's height without taking any room itself.
            Color.clear
                .containerRelativeFrame(.vertical)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { viewport = $0 }
        }
    }

    /// The mark on black, as the page's header - and where the wallet's card
    /// flies to: the frame is the card, and the mark stands in it exactly
    /// where the card's own picture has it (a little above the middle), so
    /// the card lands on it without a jump and only its ground falls away.
    private var mark: some View {
        Image("CardMarkMaxfitness")
            .resizable()
            .scaledToFit()
            .frame(width: 134, height: 81)
            .offset(y: -17.5)
            .frame(width: 250, height: 120)
            .cardAnchor(cornerRadius: 14)
            .accessibilityLabel(Text(verbatim: CardTypes.account.name))
    }

    /// Whose card it is, on the black above the sheet. A card that is not
    /// active says so here; an active one says nothing about it.
    @ViewBuilder
    private var holder: some View {
        if let snapshot = model.snapshot {
            VStack(spacing: 8) {
                if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                    Text(name)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                if snapshot.card.status.name != "ACTIVE" {
                    let colour: Color = snapshot.card.status.name == "EXPIRED" ? .red : .orange
                    Text(L(String.LocalizationValue(snapshot.card.status.name.capitalized)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(colour, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var sheet: some View {
        VStack(spacing: 18) {
            if let code = model.code {
                VStack(spacing: 4) {
                    Text("Your entry card")
                        .font(.title2.bold())
                    Text("Scan at the entrance")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                CheckInCodeView(code: code, maxHeight: Self.codeHeight)
                // Only when it has something to say: a live code keeps
                // turning and says nothing, and an empty line here would
                // still take its room under the code.
                if code.isStale || !model.isLiveCode {
                    CountdownLabel(code: code, refreshesEverySecond: model.isLiveCode, nextRefreshAt: model.nextCodeRefreshAt)
                }
                if let snapshot = model.snapshot {
                    membership(snapshot)
                }
            } else {
                ContentUnavailableView(
                    "No card yet",
                    systemImage: "creditcard",
                    description: Text("Pull to refresh once you are signed in.")
                )
                .frame(minHeight: Self.codeHeight)
            }

            switch model.status {
            case .offline, .failed, .loading: StatusFooter(status: model.status)
            default: EmptyView()
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
        .background(.white, in: UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36, style: .continuous))
        // The sheet is white whatever the phone's own appearance, and what
        // stands on it is dark on white.
        .environment(\.colorScheme, .light)
    }

    /// The gym pass and the credit, side by side under the code.
    ///
    /// The pass is read on a guess at the service's answer - no profile with
    /// a paid pass has been seen yet - so a pass the app could not name shows
    /// simply as "Gym pass".
    private func membership(_ snapshot: CardSnapshot) -> some View {
        let card = snapshot.card
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Gym pass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let plan = card.planName {
                    Text(plan == "Gym pass" ? L("Active") : plan)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    if let millis = card.validUntilMillis?.int64Value {
                        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
                        Text(L("Valid until \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Localization.locale)))"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("No gym pass")
                        .font(.subheadline.weight(.semibold))
                    // The service's own shop, in the browser: the app sells
                    // nothing itself.
                    Link(destination: MaxFitnessBrand.purchasePage) {
                        HStack(spacing: 4) {
                            Text("Buy gym pass")
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MaxFitnessBrand.goldOnLight)
                    }
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 8)
            if let credit = card.credit?.doubleValue {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("Credit")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(credit.formatted(.currency(code: card.creditCurrency ?? "CZK").precision(.fractionLength(0...2)).locale(Localization.locale)))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.955), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// The member, top right, where the service's own app has them: the photo
/// when the profile has one, the initials until then. `CardScreen` puts it
/// in the bar, beside the card's settings.
struct MaxFitnessAvatar: View {
    let snapshot: CardSnapshot?
    /// The face kept on the phone: this service sends the picture with the
    /// profile, and `CardModel` stores it - see `adoptMemberPhoto`.
    var stored: UIImage? = nil
    /// The photo is one the service's staff have yet to approve: it wears a
    /// small clock, as it does in the service's own app.
    var awaitingApproval = false
    /// Its diameter: the bar's size by default; Settings shows it larger.
    var size: CGFloat = 36

    var body: some View {
        let badge = max(14, size * 0.36)
        Group {
            if let stored {
                Image(uiImage: stored).resizable().scaledToFill()
            } else if let urlString = snapshot?.card.photoUrl, let url = URL(string: urlString) {
                CachedRemoteImage(url: url, contentMode: .fill) { standIn }
            } else {
                standIn
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            if awaitingApproval {
                Image(systemName: "clock")
                    .font(.system(size: badge * 0.64, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: badge, height: badge)
                    .background(.white, in: Circle())
                    // Inside the picture's own circle: the bar clips what
                    // hangs over its edge.
                    .padding(1)
                    .accessibilityLabel(Text("Pending verification"))
            }
        }
    }

    private var standIn: some View {
        ZStack {
            Color.white.opacity(0.14)
            if let initials {
                Text(verbatim: initials)
                    .font(.system(size: size * 0.39, weight: .semibold))
                    .foregroundStyle(MaxFitnessBrand.gold)
            } else {
                Image(systemName: "person.fill")
                    .foregroundStyle(MaxFitnessBrand.gold)
            }
        }
    }

    /// The first letters of the first and last names.
    private var initials: String? {
        let name = snapshot?.card.holderName ?? snapshot?.member?.displayName ?? ""
        let words = name.split(separator: " ")
        guard let first = words.first?.first else { return nil }
        let last = words.count > 1 ? words.last?.first : nil
        return String([first, last].compactMap { $0 }).uppercased()
    }
}
