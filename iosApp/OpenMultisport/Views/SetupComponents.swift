import SwiftUI

/// The card, at the top of every setup screen, completing as the flow goes.
///
/// It is the progress indicator: grey with an empty photo ring before anything
/// is known, then the holder's name once the account has answered, then their
/// face and a green chip once the card is here. A bar that fills would say the
/// same thing about the flow; this says it about the thing being made.
struct SetupCardHero: View {
    /// Nil until the account is known, which is what draws the placeholder.
    var name: String?
    var subtitle: String?
    var photo: UIImage?
    var chip: String // already localized by the caller
    var chipTint: Color
    /// Adds the green seal over the photo. Only the last screen sets it.
    var isSealed: Bool = false

    var body: some View {
        HStack(spacing: 13) {
            ring
            VStack(alignment: .leading, spacing: 3) {
                if let name {
                    Text(name)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    // Two bars where the name and plan will go, so the card is
                    // recognisably the same object before and after.
                    Capsule().fill(.quaternary).frame(width: 150, height: 11)
                    Capsule().fill(.quaternary).frame(width: 96, height: 9)
                }
                StatusPill(text: chip, color: chipTint)
                    .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isSealed ? Color.green.opacity(0.3) : .clear)
        }
    }

    @ViewBuilder
    private var ring: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let photo {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        (name == nil ? Color(.tertiarySystemFill) : Color.accentColor.opacity(0.09))
                        Image(systemName: "person.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(name == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accentColor.opacity(0.4)))
                    }
                }
            }
            .frame(width: 62, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay {
                if photo == nil {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(
                            name == nil ? Color(.separator) : Color.accentColor.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                        )
                }
            }

            if isSealed {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .green)
                    .offset(x: 5, y: 4)
            }
        }
    }
}

/// One step of the setup checklist.
///
/// Three states, and only one of them is tall: a step you have not reached is a
/// title, a step you have finished collapses to a tick and its answer, and the
/// live one opens in place. That is what keeps the whole flow on one screen.
enum SetupStepState: Equatable {
    /// Finished; `answer` is what you said, shown on the trailing edge.
    case done(String?)
    case active
    case waiting
    case failed
}

struct SetupStep<Content: View>: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    let state: SetupStepState
    @ViewBuilder var content: () -> Content

    init(
        _ title: LocalizedStringKey,
        detail: LocalizedStringKey? = nil,
        state: SetupStepState,
        @ViewBuilder content: @escaping () -> Content = { EmptyView() }
    ) {
        self.title = title
        self.detail = detail
        self.state = state
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                marker
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(state == .active ? .semibold : .regular))
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if case let .done(answer) = state, let answer {
                    Text(answer)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            if state == .active {
                content()
                    // Indented past the marker, so the open step reads as
                    // belonging to its row rather than to the list.
                    .padding(.leading, 50)
                    .padding(.trailing, 16)
                    .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(state == .active ? Color(.systemBackground).opacity(0.5) : .clear)
        .opacity(state == .waiting ? 0.4 : 1)
    }

    @ViewBuilder
    private var marker: some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .green)
        case .active:
            Circle()
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .frame(width: 22, height: 22)
        case .waiting:
            Circle()
                .strokeBorder(Color(.separator), lineWidth: 1.5)
                .frame(width: 22, height: 22)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 22))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
        }
    }
}

/// The steps, as one grouped card with hairlines between them.
struct SetupStepList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// A hairline between two steps, inset past the markers.
struct SetupStepDivider: View {
    var body: some View {
        Divider().padding(.leading, 50)
    }
}

/// The one thing on the screen that is worth stopping for.
///
/// Amber, boxed and iconed, because the sentence it carries - setup moves the
/// card off the official app - used to be grey footer prose under a list row,
/// where it read as boilerplate and was not read at all.
struct SetupCallout: View {
    var symbol: String = "exclamationmark.triangle.fill"
    /// Amber says "this costs you something". Anything that is merely worth
    /// knowing takes the accent colour, so the one that is a warning still
    /// reads as one.
    var tint: Color = .orange
    let lead: LocalizedStringKey
    let body_: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.footnote)
                .foregroundStyle(tint)
                .padding(.top, 1)
            (Text(lead).fontWeight(.semibold) + Text(" ")) + Text(body_)
        }
        .font(.footnote)
        .foregroundStyle(tint.opacity(0.95))
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.11))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// The single filled button, pinned to the bottom of every setup screen.
///
/// Same place on every step, so the way forward never has to be looked for, and
/// it is the only filled thing on screen so it never competes with a list row.
struct SetupPrimaryButton: View {
    let title: LocalizedStringKey
    var busy: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(.white) }
            }
            .font(.headline)
            .foregroundStyle(disabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white))
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                disabled ? AnyShapeStyle(Color(.tertiarySystemFill)) : AnyShapeStyle(Color.accentColor),
                in: Capsule()
            )
        }
        // Drawn rather than styled: `.borderedProminent` renders its disabled
        // state as a near-invisible ghost, and the whole point of a footer
        // button that never moves is that it is always in the same place, in
        // the same shape, whether or not the step is finished.
        .buttonStyle(.plain)
        .disabled(disabled || busy)
    }
}
