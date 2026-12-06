import QuartzCore
import UIKit

/// Full brightness for a screen with a code on it, eased in and out rather
/// than switched.
///
/// A jump to full brightness is a flash in the face in a dim room. The ramp
/// follows a cosine ease - slow off the mark, quick through the middle, slow
/// into the target, the bell-shaped speed curve - over most of a second up,
/// and back down in about the time a card takes to close.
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
    /// The level last handed to the system.
    private var lastSet: CGFloat = -1
    /// Set while easing back down, so a raise in the middle of it knows the real level.
    private var restoringTo: CGFloat?
    /// Counts raises and restores, so a screen can put back only what its own
    /// raise took. A card closing restores at once, but the card screen's
    /// onDisappear lands only once the close transition has fully settled -
    /// late enough for the next card to have opened and raised meanwhile.
    private var generation = 0

    /// Returns the raise's token, for `restore(raisedBy:)`.
    @discardableResult
    func raise() -> Int {
        if saved == nil {
            saved = restoringTo ?? UIScreen.main.brightness
        }
        restoringTo = nil
        ramp(to: 1.0, duration: 0.8)
        generation += 1
        return generation
    }

    /// Restores only if nothing has raised or restored since `token`'s raise:
    /// a screen leaving late must not dim the one that replaced it.
    func restore(raisedBy token: Int) {
        guard token == generation else { return }
        restore()
    }

    /// Back to the person's own level, if a raise took it. Called as a card
    /// starts to close, so the screen dims with the card going back rather
    /// than after it; the card screen's own call when it leaves is a no-op.
    func restore() {
        guard let saved else { return }
        generation += 1
        self.saved = nil
        restoringTo = saved
        ramp(to: saved, duration: 0.45)
    }

    private func ramp(to target: CGFloat, duration: CFTimeInterval) {
        from = UIScreen.main.brightness
        lastSet = from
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
        let level = from + (to - from) * CGFloat(eased)
        // Every set is a synchronous trip to the system, and the ramp runs
        // while a card flies: set at every frame, it took frames from the
        // flight and the wallet sliding back. A step the eye cannot see is
        // skipped, so a ramp is a dozen or so sets rather than one a frame.
        if t >= 1 || abs(level - lastSet) >= 0.04 {
            UIScreen.main.brightness = level
            lastSet = level
        }
        if t >= 1 {
            link?.invalidate()
            link = nil
            restoringTo = nil
        }
    }
}
