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
 * into the target) over most of a second up, a little less back down. On the
 * way down it ends on the system's own level and then hands the window back
 * to it, so automatic brightness carries on as before.
 */
object ScreenBrightness {
    private var animator: ValueAnimator? = null

    fun raise(window: Window) = ramp(window, to = 1f, durationMs = 800L, release = false)

    fun restore(window: Window) = ramp(window, to = systemLevel(window), durationMs = 600L, release = true)

    private fun ramp(window: Window, to: Float, durationMs: Long, release: Boolean) {
        val current = window.attributes.screenBrightness
        val from = if (current < 0f) systemLevel(window) else current
        animator?.cancel()
        animator = ValueAnimator.ofFloat(from, to).apply {
            // A small step needs less time: the speed stays the same.
            duration = (durationMs * kotlin.math.abs(to - from).coerceIn(0.25f, 1f)).toLong()
            interpolator = AccelerateDecelerateInterpolator()
            addUpdateListener { anim ->
                window.attributes = window.attributes.apply { screenBrightness = anim.animatedValue as Float }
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
