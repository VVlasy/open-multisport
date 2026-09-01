import Shared
import SwiftUI

struct NotificationsScreen: View {
    @EnvironmentObject private var model: CardModel
    @State private var notifications: [Shared.Notification] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var readQueue: Set<Int32> = []

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && notifications.isEmpty {
                    ProgressView()
                } else if notifications.isEmpty {
                    ContentUnavailableView(
                        "No notifications",
                        systemImage: "bell.slash",
                        description: Text("You're all caught up.")
                    )
                } else {
                    List(notifications, id: \.id) { item in
                        NotificationRow(item: item)
                            .onAppear { markSeenIfNeeded(item) }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Notifications")
            .refreshable { await loadNotifications() }
            .task { await loadNotifications() }
        }
    }

    private func loadNotifications() async {
        isLoading = true
        let result = try? await model.client.fetchNotifications()
        if let result {
            if result.isSuccess {
                notifications = result.notifications
                errorMessage = nil
            } else {
                errorMessage = result.failureMessage
            }
        }
        isLoading = false
    }

    private func markSeenIfNeeded(_ item: Shared.Notification) {
        let status = item.status
        guard status == .unseen || status == .unknown else { return }
        let id = item.id
        guard !readQueue.contains(id) else { return }
        readQueue.insert(id)
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            _ = try? await model.client.markNotificationsRead(ids: [KotlinInt(int: id)])
        }
    }
}

struct NotificationRow: View {
    let item: Shared.Notification

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: iconName)
                    .foregroundStyle(Color.accentColor)
                Text(item.title)
                    .font(.subheadline.bold())
                Spacer()
                if item.status == .unseen {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                }
            }
            if let content = item.content, !content.isEmpty {
                Text(content)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack {
                if let date = item.scheduledDate {
                    Text(formatDate(date))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if let link = item.link, let url = URL(string: link) {
                    Link("Details", destination: url)
                        .font(.caption)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var iconName: String {
        switch item.icon {
        case .benefit: return "heart.fill"
        case .discount: return "tag.fill"
        case .pin: return "mappin"
        case .card: return "creditcard.fill"
        case .star: return "star.fill"
        default: return "bell.fill"
        }
    }

    private func formatDate(_ iso: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) {
            let cal = Calendar.current
            if cal.isDateInToday(date) { return "Today" }
            return date.formatted(.dateTime.day().month().year())
        }
        return iso
    }
}
