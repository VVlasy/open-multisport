package app.openmultisport.android.ui

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.LocationOn
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.outlined.Cancel
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import app.openmultisport.android.R

/**
 * Shown once, after the first card is in the wallet: what the app would like
 * to be allowed, and why, before the system's own bare questions.
 *
 * Each permission is asked for by its own button, so the system's dialog
 * follows a tap that explained it, and either can be left for later -
 * Continue closes the screen whatever was answered. After a no the system
 * stops asking; the row then says so and opens the app's page in Settings.
 * The iPhone app's `PermissionsIntro` is the same screen.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PermissionsIntro(onDone: () -> Unit) {
    val context = LocalContext.current
    var location by remember { mutableStateOf(locationAnswer(context, asked = false)) }
    var notifications by remember { mutableStateOf(notificationsAnswer(context, asked = false)) }
    var askedLocation by remember { mutableStateOf(false) }
    var askedNotifications by remember { mutableStateOf(false) }

    val askLocation = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        askedLocation = true
        location = locationAnswer(context, asked = true)
    }
    val askNotifications = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        askedNotifications = true
        notifications = notificationsAnswer(context, asked = true)
    }
    // Back from Settings, where either may have been changed.
    LifecycleResumeEffect(Unit) {
        location = locationAnswer(context, askedLocation)
        notifications = notificationsAnswer(context, askedNotifications)
        onPauseOrDispose { }
    }

    // Closed by Continue alone: not by a swipe, a tap outside or Back.
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = { it != SheetValue.Hidden })
    ModalBottomSheet(
        onDismissRequest = {},
        sheetState = sheet,
        dragHandle = null,
        properties = ModalBottomSheetProperties(shouldDismissOnBackPress = false),
    ) {
        Column(Modifier.navigationBarsPadding()) {
            Column(
                Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(top = 28.dp),
                verticalArrangement = Arrangement.spacedBy(22.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(stringResource(R.string.intro_title), style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
                    Text(stringResource(R.string.intro_text), style = MaterialTheme.typography.bodyMedium, color = Tone.secondary)
                }
                PermissionRow(
                    icon = Icons.Default.LocationOn,
                    tint = Color(0xFF2F7CF6),
                    title = stringResource(R.string.intro_location),
                    detail = stringResource(R.string.intro_location_detail),
                    answer = location,
                ) {
                    askLocation.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
                }
                PermissionRow(
                    icon = Icons.Default.NotificationsActive,
                    tint = Color(0xFFF39C12),
                    title = stringResource(R.string.intro_notifications),
                    detail = stringResource(R.string.intro_notifications_detail),
                    answer = notifications,
                ) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        askNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
                    } else {
                        openAppSettings(context)
                    }
                }
                Spacer(Modifier.height(2.dp))
            }
            Button(
                onClick = onDone,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(top = 14.dp, bottom = 14.dp).height(52.dp),
            ) {
                Text(stringResource(R.string.intro_continue), style = MaterialTheme.typography.titleMedium)
            }
        }
    }
}

private enum class Answer { NOT_ASKED, ALLOWED, REFUSED }

@Composable
private fun PermissionRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    detail: String,
    answer: Answer,
    onAllow: () -> Unit,
) {
    val context = LocalContext.current
    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.size(44.dp).background(tint, RoundedCornerShape(11.dp)), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(24.dp))
        }
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            Text(detail, style = MaterialTheme.typography.bodyMedium, color = Tone.secondary)
            when (answer) {
                Answer.NOT_ASKED -> OutlinedButton(onClick = onAllow) { Text(stringResource(R.string.intro_allow)) }
                Answer.ALLOWED -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Icon(Icons.Default.CheckCircle, contentDescription = null, tint = Tone.green, modifier = Modifier.size(18.dp))
                    Text(stringResource(R.string.intro_allowed), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, color = Tone.green)
                }
                // The system no longer asks: the app's page in Settings is the way.
                Answer.REFUSED -> Row(
                    Modifier.clickable { openAppSettings(context) }.padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(Icons.Outlined.Cancel, contentDescription = null, tint = Tone.secondary, modifier = Modifier.size(18.dp))
                    Text(stringResource(R.string.intro_refused), style = MaterialTheme.typography.bodyMedium, color = Tone.secondary)
                }
            }
        }
    }
}

/**
 * Not granted reads as not asked until the system has been asked here and
 * said no, or says by itself that it will not ask again.
 */
private fun locationAnswer(context: Context, asked: Boolean): Answer {
    val permissions = listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
    return when {
        permissions.any { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED } -> Answer.ALLOWED
        asked -> Answer.REFUSED
        else -> Answer.NOT_ASKED
    }
}

private fun notificationsAnswer(context: Context, asked: Boolean): Answer = when {
    Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ->
        // Before Android 13 notifications are on unless switched off in Settings.
        if (NotificationManagerCompat.from(context).areNotificationsEnabled()) Answer.ALLOWED else Answer.REFUSED
    ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED -> Answer.ALLOWED
    asked -> Answer.REFUSED
    else -> Answer.NOT_ASKED
}

private fun openAppSettings(context: Context) {
    runCatching {
        context.startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }
}
