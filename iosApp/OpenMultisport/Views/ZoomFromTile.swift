import SwiftUI

/// A screen growing out of a tile, the way a window grows out of its icon
/// in the Mac's Dock.
///
/// `progress` 1 is the screen shrunk into the tile - scaled to the tile's
/// width, cut to the tile's height with the tile's rounded corners, sat
/// where the tile is - and 0 is the screen as it is. Used as a transition,
/// SwiftUI eases between the two. The scale is uniform, so the text never
/// stretches; what changes shape is the cut-out, the way the Dock's does.
struct ZoomFromTile: ViewModifier {
    let source: CGRect
    let area: CGRect
    let progress: CGFloat

    func body(content: Content) -> some View {
        // No tile to come from - a card opened by the app, not by a tap -
        // grows out of the middle of the screen instead.
        let from = source.isEmpty || area.isEmpty
            ? CGRect(x: area.midX - area.width * 0.3, y: area.midY - area.width * 0.2, width: area.width * 0.6, height: area.width * 0.4)
            : source
        let scale = area.width > 0 ? from.width / area.width : 1
        let p = progress
        let s = 1 + (scale - 1) * p
        let height = area.height + (from.height / max(scale, 0.01) - area.height) * p
        let corner = 14 / max(scale, 0.01) * p

        content
            .mask(alignment: .top) {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .frame(height: max(height, 1))
            }
            .scaleEffect(s, anchor: .top)
            .offset(x: (from.midX - area.midX) * p, y: (from.minY - area.minY) * p)
            .opacity(1 - 0.6 * p * p)
    }
}
