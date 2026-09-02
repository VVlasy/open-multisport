import SwiftUI
import UIKit

/// The graphical lead a Settings section opens with: one symbol, one sentence,
/// one semantic colour, on a tinted ground.
///
/// Deliberately one row tall. A Settings section whose first element is a
/// full-height hero card has stopped being Settings and started being a
/// dashboard — the point is to answer the section's question in a line so the
/// rest of it can get out of the way.
struct SectionStatusPanel<Icon: View>: View {
    let tint: Color
    let title: String
    var caption: String?
    var captionSymbol: String?
    var busy: Bool = false
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        HStack(spacing: 14) {
            icon()
                .font(.system(size: 28))
                .foregroundStyle(tint)
                // Fixed width so the sentence starts in the same place in every
                // state; the glyphs themselves are different widths.
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)

                if let caption {
                    Group {
                        if let captionSymbol {
                            Label(caption, systemImage: captionSymbol)
                        } else {
                            Text(caption)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            if busy { ProgressView() }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// A compact state token. For the things that are a *state* rather than a value,
/// where a bare word in the trailing half of a row reads as data.
struct StatusPill: View {
    let text: String
    var systemImage: String?
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.18))
        .foregroundStyle(color)
        .clipShape(Capsule())
    }
}

/// A long opaque identifier, on its own full-width line under a small label.
///
/// A 36-character GUID in the trailing half of a `LabeledContent` is truncated
/// to about eight legible characters, which is not enough to compare two of
/// them — and comparing two of them by eye was what this screen used to ask.
struct IdentityRow: View {
    enum Value {
        /// Set monospaced and middle-truncated: an id.
        case id(String)
        /// Set as prose. A sentence in a slot styled for hex truncates itself
        /// in the middle of a word.
        case prose(String)
    }

    let label: String
    let value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)

            switch value {
            case .id(let text):
                Text(text)
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = text
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
            case .prose(let text):
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        // Copy is a context menu — a long press — so it does not consume taps.
        // Nothing here may become a Button or take `.textSelection`: the ten
        // taps on this row are the only way into the developer section, and
        // either of those kills that gesture silently.
    }
}
