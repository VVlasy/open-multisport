import SwiftUI

/// Shows "Updated 14:32" in the over-scroll gap, only while pulling.
///
/// One component for every screen that refreshes, because the hand-rolled
/// copies of this logic have now been wrong in three different ways between
/// them. The awkward part it gets right: the resting scroll position cannot be
/// read once at `onAppear` - layout settles over the first few frames, and a
/// baseline captured early reports a permanent phantom pull, which is exactly
/// the "visible before I even touch it" bug. So the baseline follows the first
/// few geometry changes and freezes only once layout has stopped moving.
struct PullRevealedUpdated: ViewModifier {
    let lastUpdated: Date?
    /// The label's colour on a page with a ground of its own; the usual
    /// secondary grey otherwise.
    var colour: Color? = nil

    @State private var pull: CGFloat = 0
    @State private var rest: CGFloat?
    @State private var settlingSamples = 3

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { geometry in
                    let y = geometry.frame(in: .global).minY
                    Color.clear
                        .onAppear { rest = y }
                        .onChange(of: y) { _, newY in
                            if settlingSamples > 0 {
                                settlingSamples -= 1
                                rest = newY
                                pull = 0
                            } else {
                                pull = newY - (rest ?? newY)
                            }
                        }
                }
            )
            .overlay(alignment: .top) {
                if let lastUpdated, pull > 8 {
                    Text("Updated \(lastUpdated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(colour.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                        .offset(y: -16)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: pull > 8)
    }
}

extension View {
    func pullRevealedUpdated(_ lastUpdated: Date?, colour: Color? = nil) -> some View {
        modifier(PullRevealedUpdated(lastUpdated: lastUpdated, colour: colour))
    }
}
