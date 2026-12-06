import CoreLocation
import SwiftUI
import UserNotifications

/// Shown once, after the first card is in the wallet: what the app would
/// like to be allowed, and why, before the system's own bare questions.
///
/// Each permission is asked for by its own button, so the system's dialog
/// follows a tap that explained it, and either can be left for later -
/// Continue closes the screen whatever was answered. The system asks only
/// once per permission; after that the row says what was chosen and points
/// to Settings.
struct PermissionsIntro: View {
    var onDone: () -> Void
    @StateObject private var asker = PermissionAsker()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Make your cards smarter")
                            .font(.largeTitle.bold())
                        Text("Two things work better when the app is allowed a little more. Both are optional, and you can change them in Settings at any time.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    row(
                        symbol: "location.fill",
                        tint: .blue,
                        title: "Location",
                        detail: "Shows where you are on the map of places your cards get you into, and lets the app note which place you were at when you opened a card there - the start of your own visit log. Your location stays on this phone.",
                        state: asker.location,
                        action: asker.askLocation
                    )

                    row(
                        symbol: "bell.badge.fill",
                        tint: .orange,
                        title: "Notifications",
                        detail: "For alerts about your cards, such as a check-in that was refused or a photo that needs your attention.",
                        state: asker.notifications,
                        action: asker.askNotifications
                    )
                }
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: onDone) {
                    Text("Continue")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
        }
        .onAppear { asker.refresh() }
    }

    private func row(
        symbol: String,
        tint: Color,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        state: PermissionAsker.Answer,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                switch state {
                case .notAsked:
                    Button("Allow", action: action)
                        .buttonStyle(.bordered)
                        .padding(.top, 2)
                case .allowed:
                    Label("Allowed", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.green)
                case .refused:
                    // The system asks once; after a no, Settings is the way.
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        Label("Not allowed - change it in Settings", systemImage: "xmark.circle")
                            .font(.subheadline)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Asks the system for the two permissions and keeps what it answered.
@MainActor
final class PermissionAsker: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Answer { case notAsked, allowed, refused }

    @Published private(set) var location: Answer = .notAsked
    @Published private(set) var notifications: Answer = .notAsked

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
    }

    func refresh() {
        location = Self.answer(manager.authorizationStatus)
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let answer: Answer
            switch settings.authorizationStatus {
            case .notDetermined: answer = .notAsked
            case .denied: answer = .refused
            default: answer = .allowed
            }
            Task { @MainActor in self.notifications = answer }
        }
    }

    /// While the app is in use: enough for the map and for noting a place
    /// when a card is opened there.
    func askLocation() {
        manager.requestWhenInUseAuthorization()
    }

    func askNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
            Task { @MainActor in self.refresh() }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in self.location = Self.answer(status) }
    }

    private static func answer(_ status: CLAuthorizationStatus) -> Answer {
        switch status {
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .refused
        default: return .allowed
        }
    }
}
