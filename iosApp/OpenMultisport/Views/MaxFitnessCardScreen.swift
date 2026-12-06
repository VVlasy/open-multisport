import Shared
import SwiftUI

// Max Fitness's card page - see MultisportCardScreen for how a card type
// draws its own body for `CardScreen`.

/// Max Fitness's colours for its card page: black, the gold of its mark, and
/// the white sheet the code stands on.
enum MaxFitnessBrand {
    static let black = Color.black
    static let gold = Color(red: 0xD8 / 255, green: 0xB1 / 255, blue: 0x60 / 255)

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

/// Max Fitness's card page: the mark on black at the top, and a white sheet
/// rising from the bottom with the entry code on it, then whose card it is.
struct MaxFitnessCardBody: View {
    @EnvironmentObject private var model: CardModel

    private static let codeHeight: CGFloat = 280

    var body: some View {
        VStack(spacing: 4) {
            mark
            sheet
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
                CountdownLabel(code: code, refreshesEverySecond: model.isLiveCode, nextRefreshAt: model.nextCodeRefreshAt)
                if let snapshot = model.snapshot {
                    holder(snapshot)
                }
            } else {
                ContentUnavailableView(
                    "No card yet",
                    systemImage: "creditcard",
                    description: Text("Pull to refresh once you are signed in.")
                )
                .frame(minHeight: Self.codeHeight)
            }

            StatusFooter(status: model.status)
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity)
        .background(.white, in: UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36, style: .continuous))
        // The sheet is white whatever the phone's own appearance, and what
        // stands on it is dark on white.
        .environment(\.colorScheme, .light)
    }

    /// Whose card it is: the name and the member number, and the card's state.
    private func holder(_ snapshot: CardSnapshot) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if let name = snapshot.card.holderName ?? snapshot.member?.displayName {
                    Text(name)
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                if let number = snapshot.card.displayNumber {
                    Text(number)
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            Text(L(String.LocalizationValue(snapshot.card.status.name.capitalized)))
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusColour(snapshot))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(statusColour(snapshot).opacity(0.16), in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.955), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func statusColour(_ snapshot: CardSnapshot) -> Color {
        switch snapshot.card.status.name {
        case "ACTIVE": return Color(red: 0.11, green: 0.56, blue: 0.27)
        case "SUSPENDED": return .orange
        case "EXPIRED": return .red
        default: return .secondary
        }
    }
}

/// The member, top right, where the service's own app has them: the photo
/// when the profile gives one, the initials until then. `CardScreen` puts it
/// in the bar, where it opens the card's settings.
struct MaxFitnessAvatar: View {
    let snapshot: CardSnapshot?

    var body: some View {
        Group {
            if let urlString = snapshot?.card.photoUrl, let url = URL(string: urlString) {
                CachedRemoteImage(url: url, contentMode: .fill) { standIn }
            } else {
                standIn
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(Circle())
    }

    private var standIn: some View {
        ZStack {
            Color.white.opacity(0.14)
            if let initials {
                Text(verbatim: initials)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MaxFitnessBrand.gold)
            } else {
                Image(systemName: "gearshape")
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
