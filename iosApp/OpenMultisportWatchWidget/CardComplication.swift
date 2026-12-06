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
/// It shows the card, never the code. A complication is rendered on the watch
/// face where anyone can read it over your shoulder, and it updates on a budget
/// the system controls - so the check-in code here would be both a privacy leak
/// and frequently stale. The card's own artwork, tiny, is what makes it
/// recognisable among the other complications; the code is one tap away and
/// always current.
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
            // Inline is a single line of text; an image would be shrunk to
            // nothing, so this is the one family that stays typographic.
            Text(verbatim: Brand.name)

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
                        Text(verbatim: Brand.name).font(.headline)
                        Text("Open your card", bundle: .main).font(.caption2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

        case .accessoryCorner:
            // The whole corner, not a glyph-sized card: the largest card
            // that fits inside the circle the face gives the corner, the
            // label curving round it. The mark stands in until art arrives.
            Group {
                if let art = entry.art {
                    cornerCard(art)
                } else {
                    mark(side: 22)
                }
            }
            .widgetLabel(Brand.name)

        default: // .accessoryCircular, and anything added later
            ZStack {
                AccessoryWidgetBackground()
                face(side: 40)
            }
        }
    }

    /// What the small families show: the card, tiny, when one has arrived, and
    /// the app's mark until then. The mark is the fallback, not the brand - on
    /// a face full of glyphs it is the card's own colours that say which
    /// complication this is.
    @ViewBuilder
    private func face(side: CGFloat) -> some View {
        if let art = entry.art {
            // Card proportions inside a round slot: the width is the slot, the
            // height follows the 3:2 of a card, so the corners of the card stay
            // inside the circle the face draws around it.
            cardImage(art)
                .frame(width: side * 0.84, height: side * 0.56)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.09))
                .frame(width: side, height: side)
        } else {
            mark(side: side)
        }
    }

    /// The card's artwork on the face, or a neutral card when none has arrived.
    @ViewBuilder
    private func cardArt(side: CGFloat) -> some View {
        if let art = entry.art {
            cardImage(art)
                .frame(width: side * 1.5, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        } else {
            RoundedRectangle(cornerRadius: 5)
                .fill(.tertiary)
                .frame(width: side * 1.5, height: side)
                .overlay(Image(systemName: "creditcard").font(.caption2).foregroundStyle(.secondary))
        }
    }

    /// The card inscribed in the corner's circle: the widest rectangle of
    /// the art's own proportions whose corners still touch the circle, so
    /// nothing is clipped. The corner is drawn in the face's colour and
    /// treats an image as a mask - a full-colour request came back as a
    /// blank silhouette - so the art is rendered by its luminance in that
    /// colour instead, which keeps the card's design legible.
    private func cornerCard(_ art: UIImage) -> some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height)
            let aspect = max(art.size.width, 1) / max(art.size.height, 1)
            let width = diameter / (1 + 1 / (aspect * aspect)).squareRoot()
            let height = width / aspect
            Group {
                if #available(watchOS 11, *) {
                    Image(uiImage: art).resizable().widgetAccentedRenderingMode(.accentedDesaturated).scaledToFit()
                } else {
                    Image(uiImage: art).resizable().scaledToFit()
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// The art as an image that keeps its own colours. Tinted faces render
    /// every image by luminance in the face's colour, which turns a card into
    /// a smudge; watchOS 11 lets a widget opt an image out of that, and older
    /// systems get the tinted version, which is still the card's shape.
    @ViewBuilder
    private func cardImage(_ art: UIImage, fill: Bool = true) -> some View {
        let image = Image(uiImage: art).resizable()
        if #available(watchOS 11, *) {
            image.widgetAccentedRenderingMode(.fullColor).aspectRatio(contentMode: fill ? .fill : .fit)
        } else {
            image.aspectRatio(contentMode: fill ? .fill : .fit)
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
        .configurationDisplayName(Brand.name)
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
