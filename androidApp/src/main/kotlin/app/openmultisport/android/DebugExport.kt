package app.openmultisport.android

import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.content.FileProvider
import app.openmultisport.core.debug.DebugReport
import app.openmultisport.core.model.CardSnapshot
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * The developer's debug report - the twin of the iPhone app's DebugExport: a
 * text file saying what the app is, what state each card is in and which
 * server calls it made lately, to hand to whoever is helping with a fault.
 * The text itself is built in the shared core ([DebugReport]); this gathers
 * the phone's facts for it and shares the file.
 *
 * It carries no token, password, name, card or member number: server answers
 * are given by field name and kind only. The one free text in it is an error
 * message, as the app showed it.
 */
object DebugExport {

    /** What the live account's screen knows, which storage alone does not say. */
    class Live(val signedIn: Boolean, val status: CardViewModel.Status, val snapshot: CardSnapshot?, val ownCards: Int)

    /** Writes the report into the cache and opens the share sheet on it. */
    fun share(context: Context, live: Live) {
        val now = System.currentTimeMillis()
        val text = DebugReport.build(
            title = "Fitnesska debug report (Android)",
            nowMillis = now,
            facts = facts(context, live, now),
            cards = ProviderChoice.entries.map { summary(context, it, live, now) },
        )
        val stamp = SimpleDateFormat("yyyy-MM-dd'T'HHmmss", Locale.US).format(Date(now))
        val directory = File(context.cacheDir, "debug").apply { mkdirs() }
        // One report is kept: the last one made.
        directory.listFiles()?.forEach { it.delete() }
        val file = File(directory, "fitnesska-debug-$stamp.txt").apply { writeText(text) }
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
        val send = Intent(Intent.ACTION_SEND)
            .setType("text/plain")
            .putExtra(Intent.EXTRA_STREAM, uri)
            .putExtra(Intent.EXTRA_SUBJECT, file.name)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun facts(context: Context, live: Live, now: Long): List<Pair<String, String>> {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        @Suppress("DEPRECATION")
        val build = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()
        return listOf(
            "Time" to SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssZ", Locale.US).format(Date(now)),
            "Version" to "${info.versionName} ($build)",
            "System" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "Device" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "Language" to Locale.getDefault().toLanguageTag(),
            "Region" to (CoreEnvironment.region(context) ?: "none"),
            "Live account" to CoreEnvironment.providerChoice(context).name.lowercase(),
            "Accounts kept apart" to CoreEnvironment.keepsAccountsApart(context).toString(),
            "Login device mode" to CoreEnvironment.loginDeviceMode(context).name.lowercase(),
            "Own cards" to live.ownCards.toString(),
            "Review mode" to CoreEnvironment.isReviewMode(context).toString(),
        )
    }

    private fun summary(context: Context, type: ProviderChoice, live: Live, now: Long): String {
        val isLive = type == CoreEnvironment.providerChoice(context)
        val backend = CoreEnvironment.backend(context, type).name.lowercase()
        return DebugReport.summary(
            label = "${type.displayName} ($backend backend${if (isLive) ", live account" else ""})",
            signedIn = if (isLive) live.signedIn else CoreEnvironment.isSignedIn(context, type),
            status = if (isLive) describe(live.status) else "not the live account - read from storage",
            snapshot = if (isLive) live.snapshot else CoreEnvironment.storedSnapshot(context, type),
            nowMillis = now,
        )
    }

    private fun describe(status: CardViewModel.Status): String = when (status) {
        CardViewModel.Status.Idle -> "idle"
        CardViewModel.Status.Loading -> "loading"
        CardViewModel.Status.Ready -> "ready"
        CardViewModel.Status.NeedsSignIn -> "needs sign-in"
        is CardViewModel.Status.Offline -> "offline: ${status.message}"
        is CardViewModel.Status.Failed -> "failed: ${status.message}"
    }
}
