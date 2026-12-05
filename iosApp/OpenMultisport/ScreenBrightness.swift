import QuartzCore
import UIKit

/// Full brightness for a screen with a code on it, eased in and out rather
/// than switched.
///
/// A jump to full brightness is a flash in the face in a dim room. The ramp
/// follows a cosine ease - slow off the mark, quick through the middle, slow
/// into the target, the bell-shaped speed curve - over most of a second up,
/// a little less on the way back down.
///
/// One owner of the brightness for the whole app: going from one card to
/// another raises again while the previous restore is still easing down, and
/// that must restore to the person's level at the end, not to a value caught
/// half-way through the ramp.
@MainActor
final class ScreenBrightness {
    static let shared = ScreenBrightness()

    /// The person's own level, held while a code screen is up.
    private var saved: CGFloat?
    private var link: CADisplayLink?
    private var from: CGFloat = 0
    private var to: CGFloat = 0
    private var start: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0
    /// Set while easing back down, so a raise in the middle of it knows the real level.
    private var restoringTo: CGFloat?

    func raise() {
        if saved == nil {
            saved = restoringTo ?? UIScreen.main.brightness
        }
        restoringTo = nil
        ramp(to: 1.0, duration: 0.8)
    }

    /// Back to the person's own level, if a raise took it.
    func restore() {
        guard let saved else { return }
        self.saved = nil
        restoringTo = saved
        ramp(to: saved, duration: 0.6)
    }

    private func ramp(to target: CGFloat, duration: CFTimeInterval) {
        from = UIScreen.main.brightness
        to = target
        start = CACurrentMediaTime()
        // A small step needs less time: the speed stays the same.
        self.duration = duration * Double(min(1, max(0.25, abs(target - from))))
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    @objc private func step() {
        let t = duration > 0 ? min(1, (CACurrentMediaTime() - start) / duration) : 1
        let eased = 0.5 - cos(Double.pi * t) / 2
        UIScreen.main.brightness = from + (to - from) * CGFloat(eased)
        if t >= 1 {
            link?.invalidate()
            link = nil
            restoringTo = nil
        }
    }
}
