import SwiftUI
import UIKit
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
            // Inline is a single line of text; the mark would be shrunk to
            // nothing, so this is the one family that stays typographic.
            Text("OpenMultisport")

        case .accessoryRectangular:
            HStack(spacing: 8) {
                mark.frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenMultisport").font(.headline)
                    Text("Open your card").font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .accessoryCorner:
            mark
                .frame(width: 22, height: 22)
                .widgetLabel("OpenMultisport")

        default: // .accessoryCircular, and anything added later
            ZStack {
                AccessoryWidgetBackground()
                mark.padding(5)
            }
        }
    }

    /// The app's own mark. It is a white shape on transparency, exported as a
    /// template so the watch face tints it like every other complication -
    /// the full app icon would arrive as a filled square once desaturated.
    ///
    /// Loaded through UIImage so a failed asset lookup degrades to a visible
    /// SF symbol instead of rendering nothing - an empty image and a redaction
    /// skeleton look identical from the wrist, and that ambiguity has already
    /// cost a day.
    private var mark: some View {
        Group {
            if let ui = UIImage(named: "ComplicationIcon") {
                Image(uiImage: ui)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "sportscourt")
                    .resizable()
                    .scaledToFit()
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
                // Never redact. Redaction exists to hide personal data in the
                // placeholder state, and this widget has none - it is a logo
                // and the app's name. Left to its own devices the system has
                // been showing the redaction skeleton *instead of* content.
                .unredacted()
        }
        .configurationDisplayName("OpenMultisport")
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
