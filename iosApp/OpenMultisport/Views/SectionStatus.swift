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
    /// Marks the row as one that only exists because developer settings are on.
    var developerOnly: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(label)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if developerOnly { DeveloperBadge() }
            }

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
        // Copy is a context menu — a long press — rather than a Button or
        // `.textSelection`, both of which swallow taps: the row is inert on
        // purpose, and an id you cannot copy is an id you cannot report.
    }
}

/// The mark on a row that only exists because developer settings are on.
///
/// Rows inside the Developer section need no marking - the header does it.
/// These are the ones that sit among ordinary settings, where without a badge
/// they read as features the app offers everybody.
struct DeveloperBadge: View {
    var body: some View {
        Image(systemName: "hammer.fill")
            .font(.caption2)
            .foregroundStyle(.purple)
            .accessibilityLabel("Developer only")
    }
}
