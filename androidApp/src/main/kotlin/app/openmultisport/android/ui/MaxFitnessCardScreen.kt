package app.openmultisport.android.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import app.openmultisport.android.CachedRemoteImage
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.Icon
import androidx.compose.material.icons.filled.Settings
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.openmultisport.android.R
import app.openmultisport.core.model.CardSnapshot

// Max Fitness's card page - the twin of the iPhone app's MaxFitnessCardBody.
// See MultisportCardScreen for how a card type draws its own body.

/**
 * Max Fitness's colours for its card page: black, the gold of its mark, and
 * the white sheet the code stands on.
 */
object MaxFitnessBrand {
    val black = Color.Black
    val gold = Color(0xFFD8B160)
    private val ink = Color(0xFF1C1B1F)

    /** The sheet: dark on white, whatever the phone's own theme is. */
    val sheetScheme = lightColorScheme(
        primary = Color.Black,
        onPrimary = Color.White,
        surface = Color.White,
        onSurface = ink,
        onSurfaceVariant = Color(0xFF6B6B70),
        surfaceContainer = Color(0xFFF3F3F4),
    )
    val sheetInk: Color get() = ink
}

private val codeHeight = 280.dp
private val markFrameHeight = 120.dp

/**
 * Max Fitness's card page: the mark on black at the top, and a white sheet
 * rising from the bottom with the entry code on it, then whose card it is.
 * The black is MainActivity's, laid behind the page and up under the status
 * bar.
 */
@Composable
internal fun MaxFitnessCardBody(content: CardContent, actions: CardActions) {
    LightStatusBarIcons()
    BoxWithConstraints(Modifier.fillMaxSize()) {
        // The sheet runs to the bottom of the page however little is on it.
        val sheetMin = (maxHeight - 52.dp - markFrameHeight - 4.dp).coerceAtLeast(0.dp)
        Column(
            modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(Modifier.padding(horizontal = 20.dp)) {
                CardPageBar(actions, tint = MaxFitnessBrand.gold, settings = { Avatar(content.snapshot, onClick = actions.onOpenSettings) })
            }

            // The mark on black, as the page's header - and where the
            // wallet's card flies to: the frame is the card, and the mark
            // stands in it exactly where the card's own picture has it (a
            // little above the middle), so the card lands on it without a
            // jump and only its ground falls away.
            Box(Modifier.width(250.dp).height(markFrameHeight).cardAnchor(14.dp), contentAlignment = Alignment.Center) {
                Image(
                    painterResource(R.drawable.card_mark_maxfitness),
                    contentDescription = "Max Fitness",
                    modifier = Modifier.size(134.dp, 81.dp).offset(y = (-17.5).dp),
                )
            }
            Spacer(Modifier.height(4.dp))

            MaterialTheme(colorScheme = MaxFitnessBrand.sheetScheme) {
                CompositionLocalProvider(LocalContentColor provides MaxFitnessBrand.sheetInk) {
                    Sheet(content, Modifier.heightIn(min = sheetMin))
                }
            }
        }
    }
}

@Composable
private fun Sheet(content: CardContent, modifier: Modifier) {
    val code = content.code
    val facts = content.facts
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(18.dp),
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(topStart = 36.dp, topEnd = 36.dp))
            .background(Color.White)
            .padding(horizontal = 24.dp, vertical = 28.dp),
    ) {
        if (code != null) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.maxfitness_entry_card), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                Text(stringResource(R.string.maxfitness_scan_at_entrance), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            }
            CheckInCode(code, maxHeight = codeHeight)
            CountdownLabel(code, refreshesEverySecond = facts.isLiveCode, nextRefreshAtMillis = content.nextRefreshAtMillis)
            content.snapshot?.let { Holder(it) }
        } else {
            EmptyState(
                icon = Icons.Default.CreditCard,
                title = stringResource(R.string.card_none_title),
                description = stringResource(R.string.card_none_detail),
            )
        }

        StatusFooter(content.status)
        content.lastUpdatedMillis?.let {
            Text(
                stringResource(R.string.card_updated_at, formatTime(it)),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.fillMaxWidth(),
                textAlign = TextAlign.Center,
            )
        }
    }
}

/** Whose card it is: the name and the member number, and the card's state. */
@Composable
private fun Holder(snapshot: CardSnapshot) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(horizontal = 16.dp, vertical = 14.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            (snapshot.card.holderName ?: snapshot.member?.displayName)?.let {
                Text(it, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            snapshot.card.displayNumber?.let {
                Text(it, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        StatusPill(statusLabel(snapshot.card.status), statusColor(snapshot.card.status))
    }
}

/**
 * The member, top right, where the service's own app has them: the photo
 * when the profile gives one, the initials until then. It opens the card's
 * settings.
 */
@Composable
private fun Avatar(snapshot: CardSnapshot?, onClick: () -> Unit) {
    val name = snapshot?.card?.holderName ?: snapshot?.member?.displayName.orEmpty()
    val words = name.split(' ').filter { it.isNotBlank() }
    val initials = listOfNotNull(words.firstOrNull()?.firstOrNull(), words.takeIf { it.size > 1 }?.lastOrNull()?.firstOrNull())
        .joinToString("").uppercase()
    val standIn: @Composable () -> Unit = {
        Box(Modifier.fillMaxSize().background(Color.White.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
            if (initials.isNotEmpty()) {
                Text(initials, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, color = MaxFitnessBrand.gold)
            } else {
                Icon(Icons.Default.Settings, contentDescription = null, tint = MaxFitnessBrand.gold)
            }
        }
    }
    Box(
        Modifier
            .size(40.dp)
            .clip(CircleShape)
            .clickable(onClickLabel = stringResource(R.string.card_settings), onClick = onClick),
    ) {
        val photo = snapshot?.card?.photoUrl
        if (photo != null) {
            CachedRemoteImage(photo, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop, placeholder = standIn)
        } else {
            standIn()
        }
    }
}
