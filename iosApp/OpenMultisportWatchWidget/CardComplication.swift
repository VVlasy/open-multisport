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
                mark(side: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenMultisport").font(.headline)
                    Text("Open your card", bundle: .main).font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .accessoryCorner:
            mark(side: 22)
                .widgetLabel("OpenMultisport")

        default: // .accessoryCircular, and anything added later
            ZStack {
                AccessoryWidgetBackground()
                mark(side: 40)
            }
        }
    }

    /// The app's own mark, thumbnailed to the exact size the family displays.
    ///
    /// WidgetKit archives the *bitmap*, not the laid-out view: `.resizable()`
    /// shrinks pixels on screen but the archiver still sees the full asset,
    /// and it enforces a per-family pixel budget - blow it and the whole
    /// timeline fails to archive, which renders as a blank widget. That, after
    /// everything, was the blank complication: a 400px logo against a ~110px
    /// budget. So the image is downscaled *before* SwiftUI ever holds it.
    ///
    /// Loaded through UIImage so a failed lookup degrades to a visible SF
    /// symbol instead of rendering nothing - an empty image and a failure
    /// look identical from the wrist, and that ambiguity has already cost a
    /// day.
    private func mark(side: CGFloat) -> some View {
        Group {
            if let thumb = Self.thumbnail(side: side) {
                Image(uiImage: thumb)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "sportscourt")
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: side, height: side)
    }

    private static var thumbnails: [CGFloat: UIImage] = [:]

    private static func thumbnail(side: CGFloat) -> UIImage? {
        if let cached = thumbnails[side] { return cached }
        // CoreGraphics rather than preparingThumbnail(of:), which watchOS does
        // not have. 2x pixels for a 2x screen, wrapped back with the right
        // scale so the point size stays `side` and the archiver sees only
        // those pixels.
        guard let source = UIImage(named: "ComplicationIcon")?.cgImage else { return nil }
        let pixels = Int(side * 2)
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        guard let scaled = context.makeImage() else { return nil }
        let sized = UIImage(cgImage: scaled, scale: 2, orientation: .up)
        thumbnails[side] = sized
        return sized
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
