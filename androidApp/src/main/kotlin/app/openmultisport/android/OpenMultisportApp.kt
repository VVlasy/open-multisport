package app.openmultisport.android

import android.app.Application

/**
 * Process-level setup, before any screen exists.
 *
 * Two things must be live whether or not the UI ever comes up, because the
 * Data Layer launches this process in the background to deliver a watch's
 * message: the phone-watch link, and the periodic refresh that keeps the
 * watch's copy of the card from going stale while the phone app sits unopened.
 */
class OpenMultisportApp : Application() {

    override fun onCreate() {
        super.onCreate()
        CoreEnvironment.syncTracing(this)
        WearLink.get(this).activate()
        // Garmin watches mirror the phone too. Binding to Garmin Connect
        // Mobile shows nothing: without it installed the SDK just says so.
        GarminLink.get(this).activate()
        BackgroundRefresh.schedule(this)
    }
}
