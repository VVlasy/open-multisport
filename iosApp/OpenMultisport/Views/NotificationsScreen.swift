import Shared
import SwiftUI

struct NotificationsScreen: View {
    @EnvironmentObject private var model: CardModel

    /// The tab badge, owned by `RootView` but written from here.
    ///
    /// The badge used to come from its own server call while the list came from
    /// another, so the two could disagree - "2 unseen" over a screen saying you
    /// are all caught up. Deriving it from the list that is actually on screen
    /// makes that impossible.
    @Binding var unseenCount: Int

    @State private var notifications: [Shared.Notification] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var readQueue: Set<Int32> = []
    @State private var lastLoadedAt: Date?

    var body: some View {
        NavigationStack {
            // Deliberately the card screen's exact structure - one ScrollView,
            // one content stack, the same pull-label modifier - so the two
            // pages cannot drift apart in feel. The earlier List brought its
            // own top inset (the mystery gap) and its own refresh quirks.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if notifications.isEmpty {
                        Group {
                            if isLoading {
                                ProgressView()
                            } else if let errorMessage {
                                // Distinct from "you have none". Saying you are
                                // all caught up when the request failed is the
                                // app inventing an answer.
                                ContentUnavailableView {
                                    Label("Could not load notifications", systemImage: "exclamationmark.triangle")
                                } description: {
                                    Text(errorMessage)
                                } actions: {
                                    Button("Try again") { Task { await loadNotifications() } }
                                }
                            } else {
                                ContentUnavailableView(
                                    "No notifications",
                                    systemImage: "bell.slash",
                                    description: Text("You're all caught up.")
                                )
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                    } else {
                        ForEach(notifications, id: \.id) { item in
                            NotificationRow(item: item)
                                .onAppear { markSeenIfNeeded(item) }
                            Divider()
                        }
                    }
                }
                .padding()
                .pullRevealedUpdated(lastLoadedAt)
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await loadNotifications() }
            .task { await loadNotifications() }
        }
    }

    private func loadNotifications() async {
        isLoading = true
        defer { isLoading = false }

        // A nil result is cancellation, which is not a failure to report.
        guard let result = try? await model.client.fetchNotifications() else { return }

        guard result.isSuccess else {
            errorMessage = result.failureMessage ?? L("Could not reach the server")
            return
        }
        notifications = result.notifications
        errorMessage = nil
        lastLoadedAt = Date()
        unseenCount = notifications.filter { $0.status == .unseen }.count
    }

    private func markSeenIfNeeded(_ item: Shared.Notification) {
        let status = item.status
        guard status == .unseen || status == .unknown else { return }
        let id = item.id
        guard !readQueue.contains(id) else { return }
        readQueue.insert(id)
        unseenCount = max(0, unseenCount - 1)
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
            if cal.isDateInToday(date) { return L("Today") }
            return date.formatted(.dateTime.day().month().year())
        }
        return iso
    }
}
