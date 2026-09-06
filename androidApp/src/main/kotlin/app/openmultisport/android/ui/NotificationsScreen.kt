package app.openmultisport.android.ui

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.LocalOffer
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material.icons.filled.Place
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.R
import app.openmultisport.core.model.Notification
import app.openmultisport.core.model.NotificationIcon
import app.openmultisport.core.model.NotificationStatus
import app.openmultisport.core.provider.multisport.MultisportEndpoints
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NotificationsScreen(viewModel: CardViewModel) {
    val scope = rememberCoroutineScope()
    var notifications by remember { mutableStateOf<List<Notification>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var isRefreshing by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var lastLoadedAt by remember { mutableStateOf<Long?>(null) }
    val readQueue = remember { mutableSetOf<Int>() }
    val unreachable = stringResource(R.string.notif_could_not_reach)

    suspend fun load() {
        isLoading = true
        val result = viewModel.fetchNotifications()
        isLoading = false
        isRefreshing = false
        if (!result.isSuccess) {
            errorMessage = result.failureMessage ?: unreachable
            return
        }
        notifications = result.notifications
        errorMessage = null
        lastLoadedAt = System.currentTimeMillis()
        // The badge is derived from the list on screen, so the two cannot
        // disagree - "2 unseen" over a page saying you are all caught up.
        viewModel.setUnseenCount(notifications.count { it.status == NotificationStatus.UNSEEN })
    }

    LaunchedEffect(Unit) { load() }

    Scaffold(
        topBar = { TopAppBar(title = { Text(stringResource(R.string.notif_title)) }) },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = { isRefreshing = true; scope.launch { load() } },
            modifier = Modifier.fillMaxSize().padding(padding),
        ) {
            if (notifications.isEmpty()) {
                Box(Modifier.fillMaxSize().padding(top = 24.dp), contentAlignment = Alignment.TopCenter) {
                    when {
                        isLoading -> CircularProgressIndicator()
                        // Distinct from "you have none". Saying you are all
                        // caught up when the request failed is the app inventing an answer.
                        errorMessage != null -> EmptyState(
                            icon = Icons.Default.Warning,
                            title = stringResource(R.string.notif_could_not_load),
                            description = errorMessage,
                            action = { Button(onClick = { scope.launch { load() } }) { Text(stringResource(R.string.common_try_again)) } },
                        )
                        else -> EmptyState(
                            icon = Icons.Default.NotificationsOff,
                            title = stringResource(R.string.notif_none_title),
                            description = stringResource(R.string.notif_none_detail),
                        )
                    }
                }
            } else {
                LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp)) {
                    items(notifications, key = { it.id }) { item ->
                        NotificationRow(item)
                        // Mark seen as it scrolls into view, once, debounced in the model.
                        LaunchedEffect(item.id) {
                            val status = item.status
                            if ((status == NotificationStatus.UNSEEN || status == NotificationStatus.UNKNOWN) && readQueue.add(item.id)) {
                                viewModel.setUnseenCount(viewModel.unseenCount.value - 1)
                                viewModel.markNotificationRead(item.id)
                            }
                        }
                        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    }
                    lastLoadedAt?.let {
                        item {
                            Text(
                                stringResource(R.string.card_updated_at, formatTime(it)),
                                style = MaterialTheme.typography.labelSmall,
                                color = Tone.secondary,
                                modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun NotificationRow(item: Notification) {
    val context = LocalContext.current
    Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth().padding(vertical = 10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(
                when (item.icon) {
                    NotificationIcon.BENEFIT -> Icons.Default.Favorite
                    NotificationIcon.DISCOUNT -> Icons.Default.LocalOffer
                    NotificationIcon.PIN -> Icons.Default.Place
                    NotificationIcon.CARD -> Icons.Default.CreditCard
                    NotificationIcon.STAR -> Icons.Default.Star
                    NotificationIcon.UNKNOWN -> Icons.Default.Notifications
                },
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(18.dp),
            )
            Text(item.title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            if (item.status == NotificationStatus.UNSEEN) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary))
            }
        }
        item.content?.takeIf { it.isNotEmpty() }?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = Tone.secondary, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            item.scheduledDate?.let {
                Text(formatNotificationDate(it), style = MaterialTheme.typography.labelSmall, color = Tone.secondary)
            }
            Spacer(Modifier.weight(1f))
            item.link?.takeIf { it.isNotEmpty() }?.let { link ->
                TextButton(onClick = { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, link.toUri())) } }) {
                    Text(stringResource(R.string.notif_details), style = MaterialTheme.typography.labelMedium)
                }
            }
        }
    }
}

/** "Today", else the date, from the ISO stamp the API sends. */
@Composable
private fun formatNotificationDate(iso: String): String {
    val today = stringResource(R.string.common_today)
    val millis = parseIso(iso) ?: return iso
    val now = Calendar.getInstance()
    val then = Calendar.getInstance().apply { timeInMillis = millis }
    if (now.get(Calendar.YEAR) == then.get(Calendar.YEAR) && now.get(Calendar.DAY_OF_YEAR) == then.get(Calendar.DAY_OF_YEAR)) return today
    return formatDate(millis)
}

private fun parseIso(iso: String): Long? {
    val trimmed = iso.trim()
    val patterns = listOf("yyyy-MM-dd'T'HH:mm:ss.SSSX", "yyyy-MM-dd'T'HH:mm:ssX", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd")
    for (pattern in patterns) {
        val parsed = runCatching {
            SimpleDateFormat(pattern, Locale.US).apply {
                if (!pattern.endsWith("X")) timeZone = TimeZone.getTimeZone("UTC")
            }.parse(trimmed.replace(Regex("(\\.\\d{3})\\d+"), "$1"))
        }.getOrNull()
        if (parsed != null) return parsed.time
    }
    return null
}

@Suppress("unused")
private val regions = MultisportEndpoints.REGIONS
