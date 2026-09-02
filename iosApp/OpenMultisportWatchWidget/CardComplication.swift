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
    var summary: SharedCardFace.Summary?
    var art: UIImage?
}

/// Reads the shared card face and downsizes its art once, so the archiver only
/// ever sees a thumbnail. WidgetKit archives the bitmap, not the view - a
/// full-size card image would blow the per-family budget and blank the whole
/// complication, the same trap the app mark had.
private func loadEntry() -> CardEntry {
    guard let (summary, art) = SharedCardFace.read(), summary.hasCard else {
        return CardEntry(date: .now)
    }
    return CardEntry(date: .now, summary: summary, art: art.map { thumbnail($0, maxSide: 48) })
}

private func thumbnail(_ image: UIImage, maxSide: CGFloat) -> UIImage {
    guard let cg = image.cgImage else { return image }
    let scale: CGFloat = 2
    let w = image.size.width, h = image.size.height
    let ratio = min(maxSide / max(w, h), 1)
    let pxW = Int(w * ratio * scale), pxH = Int(h * ratio * scale)
    guard pxW > 0, pxH > 0, let ctx = CGContext(
        data: nil, width: pxW, height: pxH, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return image }
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
    guard let out = ctx.makeImage() else { return image }
    return UIImage(cgImage: out, scale: scale, orientation: .up)
}

struct CardProvider: TimelineProvider {
    func placeholder(in context: Context) -> CardEntry {
        CardEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (CardEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CardEntry>) -> Void) {
        // Content changes only when the card does, and the watch app reloads the
        // timeline itself then - so never ask to be woken on a clock, leaving
        // the whole background budget for the check-in that keeps the 48-hour
        // window honest.
        completion(Timeline(entries: [loadEntry()], policy: .never))
    }
}

struct CardComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CardEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            // Inline is a single line of text; the mark would be shrunk to
            // nothing, so this is the one family that stays typographic.
            Text("OpenMultisport")

        case .accessoryRectangular:
            if let card = entry.summary {
                HStack(spacing: 7) {
                    cardArt(side: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        if !card.plan.isEmpty {
                            Text(card.plan).font(.headline).lineLimit(1)
                        }
                        // The whole number, not a masked tail: on the card
                        // face it is the thing you glance at, and the provider
                        // already masks it if it wants to.
                        Text(card.number)
                            .font(.caption2).monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if card.active {
                            Label("Active", systemImage: "checkmark.seal.fill")
                                .font(.caption2).labelStyle(.titleAndIcon)
                                .foregroundStyle(.green).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 8) {
                    mark(side: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("OpenMultisport").font(.headline)
                        Text("Open your card", bundle: .main).font(.caption2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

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

    /// The card's artwork on the face, or a neutral card when none has arrived.
    @ViewBuilder
    private func cardArt(side: CGFloat) -> some View {
        if let art = entry.art {
            Image(uiImage: art)
                .resizable()
                .scaledToFill()
                .frame(width: side * 1.5, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        } else {
            RoundedRectangle(cornerRadius: 5)
                .fill(.tertiary)
                .frame(width: side * 1.5, height: side)
                .overlay(Image(systemName: "creditcard").font(.caption2).foregroundStyle(.secondary))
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
        StaticConfiguration(kind: "app.openmultisport.card", provider: CardProvider()) { entry in
            CardComplicationView(entry: entry)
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
