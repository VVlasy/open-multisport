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
        WearLink.get(this).activate()
        // The Garmin link binds to Garmin Connect Mobile - only for a member
        // who chose a Garmin, as on iOS, where that is when Bluetooth is
        // first asked for.
        WatchChoice.load(this)
        GarminLink.get(this).activateIfChosen()
        BackgroundRefresh.schedule(this)
    }
}
