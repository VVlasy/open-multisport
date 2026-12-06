import SwiftUI

// Opening a card is the Wallet app's: the card itself leaves its place in the
// stack and flies to where its page shows the card - the art thumbnail beside
// the card's facts, the coloured header of a card of your own, the branded
// card on an account's page - changing shape and corners on the way and handing over to
// it as it lands, while the page comes up around it and the other cards slide
// down out of the way. Closing flies it back down into its slot.
//
// The page marks where its card sits with `cardAnchor()`; the root measures
// that, flies a copy of the tile between the slot and the anchor, and hides
// the real one at each end while the copy is in the air.

extension EnvironmentValues {
    /// False while the card is in the air: the page's own copy of it stays
    /// hidden until the flying one lands on it.
    @Entry var cardLanded: Bool = true
    /// Where a page's card sits, in global coordinates, and its corner
    /// radius, for the flight to aim at.
    @Entry var reportCardAnchor: ((CardAnchorFrame) -> Void)? = nil
}

/// The spot on a page the card flies to.
struct CardAnchorFrame: Equatable {
    var rect: CGRect
    var cornerRadius: CGFloat
    static let none = CardAnchorFrame(rect: .zero, cornerRadius: WalletCardFace.cornerRadius)
}

extension View {
    /// Marks this view as the page's card, the place the wallet's card flies to.
    func cardAnchor(cornerRadius: CGFloat) -> some View {
        modifier(CardAnchor(cornerRadius: cornerRadius))
    }
}

private struct CardAnchor: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.cardLanded) private var landed
    @Environment(\.reportCardAnchor) private var report

    func body(content: Content) -> some View {
        content
            .opacity(landed ? 1 : 0)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                report?(CardAnchorFrame(rect: $0, cornerRadius: cornerRadius))
            }
    }
}

/// The copy of the card in the air: at `progress` 0 it is the tile in the
/// stack, at 1 the card on the page. Animatable, so it is laid out on every
/// frame of the spring rather than cross-faded between the two ends. The
/// tile's words go on the way: the page draws the card its own way, so what
/// arrives is the card's shape and colour, and the page's copy takes over.
struct FlyingCard: View, Animatable {
    let tile: WalletTile
    /// Both in the coordinates of the view this is placed in.
    let from: CGRect
    let to: CGRect
    var toCornerRadius: CGFloat = WalletCardFace.cornerRadius
    /// Where the top of the next card down the stack is at `progress` 0, in
    /// the same coordinates as `from`. That card lies over this one in the
    /// stack; it slides `awayDistance` down as the flight goes out and back
    /// up as it returns, on the same progress. The flying card is cut off at
    /// its top, so it is always under it - never across it - and is whole
    /// once that card is out of the way. Nil for the last card, which
    /// nothing lies over.
    var nextCardTopAtHome: CGFloat? = nil
    var awayDistance: CGFloat = 0
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        // Held between the two ends: the spring runs a touch past them, and a
        // card that shrank past its place and then snapped to the page's own
        // copy was a visible jump in size as it landed.
        let p = min(max(progress, 0), 1)
        let target = to.isEmpty ? from : to
        let rect = CGRect(
            x: from.minX + (target.minX - from.minX) * p,
            y: from.minY + (target.minY - from.minY) * p,
            width: from.width + (target.width - from.width) * p,
            height: from.height + (target.height - from.height) * p
        )
        let corner = WalletCardFace.cornerRadius + (toCornerRadius - WalletCardFace.cornerRadius) * p
        // The next card down, where it is now, in this card's own
        // coordinates - on the same held progress the stack moves it by.
        let next = nextCardTopAtHome.map { top in
            CGRect(
                x: from.minX - rect.minX,
                y: top + awayDistance * p - rect.minY,
                width: from.width,
                height: from.height
            )
        }
        WalletCardFace(tile: tile, textOpacity: Double(max(0, 1 - p * 1.6)), cornerRadius: corner)
            .frame(width: max(rect.width, 1), height: max(rect.height, 1))
            // One shadow the whole way: a blur whose radius changed on every
            // frame was the costliest thing in the flight. Before the hole
            // below, so the hole takes the shadow too: cast into it, the
            // shadow lay over the top edge of the next card down.
            .shadow(color: .black.opacity(0.26), radius: 10, y: 5)
            // Under the next card, not cut off at a line: the shape of that
            // card, rounded corners and all, is taken out of this one, so its
            // corners show this card behind them as they do in the stack. A
            // straight cut left them on the page behind - black on a black
            // card, which looked like a card with no corners.
            .mask {
                if let next {
                    Path { path in
                        path.addRect(CGRect(x: -40, y: -40, width: rect.width + 80, height: rect.height + 80))
                        path.addRoundedRect(
                            in: next,
                            cornerSize: CGSize(width: WalletCardFace.cornerRadius, height: WalletCardFace.cornerRadius),
                            style: .continuous
                        )
                    }
                    .fill(style: FillStyle(eoFill: true))
                } else {
                    Rectangle().padding(-40)
                }
            }
            .offset(x: rect.minX, y: rect.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
    }
}

/// The page around the card: it comes up as the card flies in and goes as
/// the card flies back, mostly in the second half of the way in and the
/// first half of the way out, so the card is seen leaving and arriving.
struct PageFade: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = min(max((progress - 0.25) / 0.7, 0), 1)
        content.opacity(Double(t * t * (3 - 2 * t)))
    }
}
