package app.openmultisport.android.ui

import app.openmultisport.android.cards.CardTypes
import androidx.compose.ui.unit.Dp
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import app.openmultisport.android.AvatarStore
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.runtime.remember
import app.openmultisport.android.CachedRemoteImage
import androidx.compose.ui.layout.ContentScale
import androidx.compose.material3.Icon
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.foundation.shape.CircleShape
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
import app.openmultisport.android.CardViewModel
import app.openmultisport.core.model.CardStatus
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
    /** The same gold, deepened enough to read as text on the white sheet. */
    val goldOnLight = Color(0xFFA67C2B)

    /** Where the service sells its gym passes. */
    const val PURCHASE_PAGE = "https://www.maxfitness.cz/en/purchase"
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
 * Max Fitness's card page: the mark on black, the member's name under it, and
 * a white sheet standing on the bottom of the page with the entry code. The
 * member's number is not on the page - it is in the card's settings. The
 * black is MainActivity's, laid behind the page and up under the status bar.
 */
@Composable
internal fun MaxFitnessCardBody(content: CardContent, actions: CardActions) {
    LightStatusBarIcons()
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val page = maxHeight
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            // As tall as the page at least, with the room left over shared
            // out above and below the mark: the bar stays at the top and the
            // sheet stands on the bottom, however much black that leaves.
            Column(
                modifier = Modifier.fillMaxWidth().heightIn(min = page),
                verticalArrangement = Arrangement.SpaceBetween,
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(Modifier.padding(horizontal = 20.dp)) {
                    val context = LocalContext.current
                    val facts = content.facts
                    // The face kept on the phone: this service sends the
                    // picture with the profile, and the view model stores it.
                    val stored = remember(facts.providerId, facts.accountId, content.avatarRevision) {
                        AvatarStore.load(context, facts.providerId, facts.accountId)
                    }
                    CardPageBar(
                        actions,
                        tint = MaxFitnessBrand.gold,
                        // Its mark and name beside the way back, as MultiSport's page has.
                        title = CardTypes.account(facts.providerChoice),
                        titleColor = Color.White,
                        // Like the gear, it opens the card's settings, where
                        // the photo and its verification are.
                        beside = {
                            Box(Modifier.clip(CircleShape).clickable(onClick = actions.onOpenSettings)) {
                                MaxFitnessAvatar(content.snapshot, stored, content.photoAwaitingApproval)
                            }
                        },
                    )
                }

                // The mark on black - and where the wallet's card flies to:
                // the frame is the card, and the mark stands in it exactly
                // where the card's own picture has it (a little above the
                // middle), so the card lands on it without a jump and only
                // its ground falls away.
                Box(Modifier.width(250.dp).height(markFrameHeight).cardAnchor(14.dp), contentAlignment = Alignment.Center) {
                    Image(
                        painterResource(R.drawable.card_mark_maxfitness),
                        contentDescription = "Max Fitness",
                        modifier = Modifier.size(134.dp, 81.dp).offset(y = (-17.5).dp),
                    )
                }

                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    content.snapshot?.let { Holder(it) }
                    Spacer(Modifier.height(18.dp))
                    MaterialTheme(colorScheme = MaxFitnessBrand.sheetScheme) {
                        CompositionLocalProvider(LocalContentColor provides MaxFitnessBrand.sheetInk) {
                            Sheet(content)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Sheet(content: CardContent) {
    val code = content.code
    val facts = content.facts
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(18.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(topStart = 36.dp, topEnd = 36.dp))
            .background(Color.White)
            // Room at the bottom for the card's own bar, which floats over the sheet.
            .padding(start = 24.dp, end = 24.dp, top = 28.dp, bottom = 104.dp),
    ) {
        if (code != null) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.maxfitness_entry_card), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                Text(stringResource(R.string.maxfitness_scan_at_entrance), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            }
            CheckInCode(code, maxHeight = codeHeight)
            // Only when it has something to say: a live code keeps turning
            // and says nothing, and an empty line would still take its room.
            if (code.isStale || !facts.isLiveCode) {
                CountdownLabel(code, refreshesEverySecond = facts.isLiveCode, nextRefreshAtMillis = content.nextRefreshAtMillis)
            }
            content.snapshot?.let { Membership(it) }
        } else {
            EmptyState(
                icon = Icons.Default.CreditCard,
                title = stringResource(R.string.card_none_title),
                description = stringResource(R.string.card_none_detail),
            )
        }

        when (content.status) {
            is CardViewModel.Status.Offline, is CardViewModel.Status.Failed, CardViewModel.Status.Loading -> StatusFooter(content.status)
            else -> Unit
        }
    }
}

/**
 * The gym pass and the credit, side by side under the code. The pass is read
 * on a guess at the service's answer - no profile with a paid pass has been
 * seen yet - so a pass the app could not name shows simply as active.
 */
@Composable
private fun Membership(snapshot: CardSnapshot) {
    val card = snapshot.card
    Row(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(horizontal = 16.dp, vertical = 12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(stringResource(R.string.maxfitness_gym_pass), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            val plan = card.planName
            if (plan != null) {
                Text(if (plan == "Gym pass") stringResource(R.string.status_active) else plan, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                card.validUntilMillis?.let {
                    Text(stringResource(R.string.card_valid_until, formatDate(it)), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            } else {
                Text(stringResource(R.string.maxfitness_no_gym_pass), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                // The service's own shop, in the browser: the app sells
                // nothing itself.
                val context = LocalContext.current
                Text(
                    stringResource(R.string.maxfitness_buy_gym_pass) + " ↗",
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = MaxFitnessBrand.goldOnLight,
                    modifier = Modifier
                        .padding(top = 3.dp)
                        .clickable {
                            runCatching {
                                context.startActivity(
                                    android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(MaxFitnessBrand.PURCHASE_PAGE))
                                        .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                                )
                            }
                        }
                        .padding(vertical = 2.dp),
                )
            }
        }
        card.credit?.let { credit ->
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(stringResource(R.string.maxfitness_credit), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                val money = remember(credit, card.creditCurrency) {
                    java.text.NumberFormat.getCurrencyInstance().apply {
                        currency = java.util.Currency.getInstance(card.creditCurrency ?: "CZK")
                        minimumFractionDigits = 0
                    }.format(credit)
                }
                Text(money, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

/**
 * Whose card it is, on the black above the sheet. A card that is not active
 * says so here; an active one says nothing about it.
 */
@Composable
private fun Holder(snapshot: CardSnapshot) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp),
    ) {
        (snapshot.card.holderName ?: snapshot.member?.displayName)?.let {
            Text(
                it,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                textAlign = TextAlign.Center,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (snapshot.card.status != CardStatus.ACTIVE) {
            Text(
                statusLabel(snapshot.card.status),
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = Color.Black,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (snapshot.card.status == CardStatus.EXPIRED) Tone.red else Tone.orange)
                    .padding(horizontal = 10.dp, vertical = 4.dp),
            )
        }
    }
}

/**
 * The member, top right, where the service's own app has them: the photo
 * when the profile has one, the initials until then. It stands beside the
 * card's settings.
 */
@Composable
internal fun MaxFitnessAvatar(snapshot: CardSnapshot?, stored: android.graphics.Bitmap?, awaitingApproval: Boolean, size: Dp = 36.dp) {
    val name = snapshot?.card?.holderName ?: snapshot?.member?.displayName.orEmpty()
    val words = name.split(' ').filter { it.isNotBlank() }
    val initials = listOfNotNull(words.firstOrNull()?.firstOrNull(), words.takeIf { it.size > 1 }?.lastOrNull()?.firstOrNull())
        .joinToString("").uppercase()
    val standIn: @Composable () -> Unit = {
        Box(Modifier.fillMaxSize().background(Color.White.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
            if (initials.isNotEmpty()) {
                Text(initials, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, color = MaxFitnessBrand.gold)
            } else {
                Icon(Icons.Default.Person, contentDescription = null, tint = MaxFitnessBrand.gold)
            }
        }
    }
    // A photo the service's staff have yet to approve wears a small clock,
    // as it does in the service's own app.
    Box(contentAlignment = Alignment.BottomEnd) {
        Box(Modifier.size(size).clip(CircleShape)) {
            val photo = snapshot?.card?.photoUrl
            if (stored != null) {
                Image(stored.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            } else if (photo != null) {
                CachedRemoteImage(photo, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop, placeholder = standIn)
            } else {
                standIn()
            }
        }
        if (awaitingApproval) {
            Icon(
                Icons.Default.Schedule,
                contentDescription = stringResource(R.string.multisport_photo_pending),
                tint = Color.Black,
                modifier = Modifier.offset(x = 3.dp, y = 3.dp).size(maxOf(15.dp, size * 0.36f)).background(Color.White, CircleShape).padding(2.dp),
            )
        }
    }
}
