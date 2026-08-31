import Shared
import SwiftUI

struct VisitsScreen: View {
    @EnvironmentObject private var model: CardModel

    var body: some View {
        NavigationStack {
            List {
                if let visits = model.snapshot?.recentVisits, !visits.isEmpty {
                    ForEach(visits, id: \.id) { visit in
                        VisitRow(visit: visit)
                    }
                } else {
                    ContentUnavailableView(
                        "No visits yet",
                        systemImage: "list.bullet",
                        description: Text("Check-ins appear here once the provider reports them.")
                    )
                }
            }
            .navigationTitle("History")
            .refreshable { await model.load(forceRefresh: true) }
        }
    }
}

struct VisitRow: View {
    let visit: Visit

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(visit.facilityName).font(.body)
                HStack(spacing: 6) {
                    if let city = visit.facilityCity {
                        Text(city)
                    }
                    if let service = visit.serviceName {
                        Text("· \(service)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(date, format: .dateTime.day().month(.abbreviated))
                    .font(.caption)
                Text(date, format: .dateTime.hour().minute())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if visit.status.name == "REJECTED" {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            }
        }
    }

    private var date: Date {
        Date(timeIntervalSince1970: Double(visit.enteredAtMillis) / 1000)
    }
}
