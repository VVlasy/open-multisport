package app.openmultisport.android.ui

import android.animation.ValueAnimator
import android.provider.Settings
import android.view.Window
import android.view.WindowManager
import android.view.animation.AccelerateDecelerateInterpolator
import androidx.core.animation.doOnEnd

/**
 * Full brightness for a screen with a code on it, eased in and out rather
 * than switched - the twin of the iPhone app's `ScreenBrightness`.
 *
 * A jump to full brightness is a flash in the face in a dim room. The ramp
 * follows a cosine ease (slow off the mark, quick through the middle, slow
 * into the target) over most of a second up, and back down in about the
 * time a card takes to close. On the
 * way down it ends on the system's own level and then hands the window back
 * to it, so automatic brightness carries on as before.
 */
object ScreenBrightness {
    private var animator: ValueAnimator? = null
    /** Whether a raise is holding the screen up: only that has anything to restore. */
    private var raised = false
    /**
     * Counts raises and restores, so a screen can put back only what its own
     * raise took: a card screen leaving late must not dim the one that
     * replaced it.
     */
    private var generation = 0

    /** Returns the raise's token, for the screen's own [restore]. */
    fun raise(window: Window): Int {
        raised = true
        ramp(window, to = 1f, durationMs = 800L, release = false)
        return ++generation
    }

    /** Restores only if nothing has raised or restored since [raisedBy]'s raise. */
    fun restore(window: Window, raisedBy: Int) {
        if (raisedBy == generation) restore(window)
    }

    /**
     * Back to the system's level, if a raise took it. Called as a card starts
     * to close, so the screen dims with the card going back rather than after
     * it; the card screen's own call when it leaves is then a no-op.
     */
    fun restore(window: Window) {
        if (!raised) return
        raised = false
        generation++
        ramp(window, to = systemLevel(window), durationMs = 450L, release = true)
    }

    private fun ramp(window: Window, to: Float, durationMs: Long, release: Boolean) {
        val current = window.attributes.screenBrightness
        val from = if (current < 0f) systemLevel(window) else current
        animator?.cancel()
        animator = ValueAnimator.ofFloat(from, to).apply {
            // A small step needs less time: the speed stays the same.
            duration = (durationMs * kotlin.math.abs(to - from).coerceIn(0.25f, 1f)).toLong()
            interpolator = AccelerateDecelerateInterpolator()
            // Each set relays the window out, and the ramp runs while a card
            // flies: a step the eye cannot see is skipped, so a ramp is a
            // dozen or so sets rather than one a frame.
            var lastSet = from
            addUpdateListener { anim ->
                val level = anim.animatedValue as Float
                if (anim.animatedFraction >= 1f || kotlin.math.abs(level - lastSet) >= 0.04f) {
                    window.attributes = window.attributes.apply { screenBrightness = level }
                    lastSet = level
                }
            }
            if (release) {
                doOnEnd {
                    window.attributes = window.attributes.apply {
                        screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    }
                }
            }
            start()
        }
    }

    /** The system's level as a window fraction; mid-scale when it cannot be read. */
    private fun systemLevel(window: Window): Float = runCatching {
        Settings.System.getInt(window.context.contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255f
    }.getOrDefault(0.5f).coerceIn(0.02f, 1f)
}
