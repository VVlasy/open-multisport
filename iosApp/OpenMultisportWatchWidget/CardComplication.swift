import SwiftUI
import WidgetKit

/// A watch-face complication whose only job is to open the app.
///
/// docs/WATCH.md calls this the biggest usability win left, and the reason is
/// arithmetic: from the face, the app list is a press, a scroll and a tap. From
/// a complication it is one tap, which is the difference between having the
/// code up before you reach the turnstile and holding up the queue.
///
/// It deliberately shows nothing about the card. A complication is rendered on
/// the watch face where anyone can read it over your shoulder, and it updates on
/// a budget the system controls - so a code or a member number here would be
/// both a small privacy leak and frequently stale. The card itself is one tap
/// away and always current.
struct CardEntry: TimelineEntry {
    let date: Date
}

struct CardProvider: TimelineProvider {
    func placeholder(in context: Context) -> CardEntry {
        CardEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (CardEntry) -> Void) {
        completion(CardEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CardEntry>) -> Void) {
        // Nothing here changes with time, so never ask to be woken again. That
        // leaves the app's whole background budget for the check-in that keeps
        // the 48-hour window honest.
        completion(Timeline(entries: [CardEntry(date: .now)], policy: .never))
    }
}

struct CardComplicationView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("Check in", systemImage: "qrcode")

        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "qrcode")
                    .font(.title2)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Check in").font(.headline)
                    Text("Open your card").font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .accessoryCorner:
            Image(systemName: "qrcode")
                .font(.title)
                .widgetLabel("Check in")

        default: // .accessoryCircular, and anything added later
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "qrcode")
                    .font(.title2)
            }
        }
    }
}

struct CardComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.openmultisport.card", provider: CardProvider()) { _ in
            CardComplicationView()
                // Required on watchOS 10+; accessory widgets are tinted by the
                // face, so the container itself stays out of the way.
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Check in")
        .description("Opens your card, one tap from the watch face.")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryCorner,
            .accessoryInline,
            .accessoryRectangular,
        ])
    }
}

@main
struct OpenMultisportWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        CardComplication()
    }
}
