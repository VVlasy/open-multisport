package app.openmultisport.android

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * Keeps the watch's copy of the card from going stale while the phone app
 * sits unopened for days.
 *
 * Best effort by definition - the system decides if and when this runs - so
 * nothing depends on it. For a MultiSport credential the watch is fine
 * regardless; it only matters for the photo status and for a card whose
 * details changed. The Apple app has `BGAppRefreshTask` for the same job.
 */
class RefreshWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        val client = CoreEnvironment.client(applicationContext)
        if (!client.isSignedIn) return Result.success()
        val link = WearLink.get(applicationContext)
        val snapshot = link.loadSnapshot(forceRefresh = true) ?: return Result.retry()
        link.reconcile(snapshot)
        // A Garmin holding the card has no internet of its own; this refresh
        // is what renews its 48-hour lease.
        GarminLink.get(applicationContext).reconcile(snapshot)
        return Result.success()
    }
}

object BackgroundRefresh {
    private const val NAME = "open-multisport-refresh"

    fun schedule(context: Context) {
        val request = PeriodicWorkRequestBuilder<RefreshWorker>(6, TimeUnit.HOURS)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        WorkManager.getInstance(context.applicationContext)
            .enqueueUniquePeriodicWork(NAME, ExistingPeriodicWorkPolicy.KEEP, request)
    }
}
