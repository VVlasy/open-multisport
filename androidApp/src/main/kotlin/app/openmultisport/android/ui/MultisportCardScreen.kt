package app.openmultisport.android.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.HourglassEmpty
import androidx.compose.material.icons.filled.QrCode2
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material.icons.filled.Watch
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.CreditCard
import androidx.compose.material.icons.outlined.EventAvailable
import androidx.compose.material.icons.outlined.FitnessCenter
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.openmultisport.android.AvatarStore
import app.openmultisport.android.CachedRemoteImage
import app.openmultisport.android.LoginDeviceMode
import app.openmultisport.android.R
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.PhotoVerificationStatus
import app.openmultisport.core.model.UsageSummary

/**
 * The card screen the way the official MultiSport app lays it out.
 *
 * Reconstructed from the official app's store screenshots, pending its
 * decompiled page definitions: a white title bar with the page name centred,
 * a "drag to refresh" hint, the card artwork large across the page, one dark
 * pill that opens the QR on a page of its own, then the holder on a white
 * card - name, plan, a teal "Active" chip, the photo with its "Verified"
 * badge - and the card's facts as icon rows below. The official app has no
 * watch, so the hand-off lives in the title bar, where that app keeps its
 * own extras.
 */
@Composable
internal fun MultisportCardBody(content: CardContent, actions: CardActions) {
    val snapshot = content.snapshot
    val code = content.code
    val facts = content.facts
    val showsCardDetails = !facts.needsCardSetup || facts.isRegisteredElsewhere
    var showCodePage by remember { mutableStateOf(false) }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        MultisportTitleBar(
            title = stringResource(R.string.multisport_my_card),
            trailing = {
                if (snapshot != null && showsCardDetails && !facts.isCardOnWatch) {
                    IconButton(onClick = actions.onTransfer) {
                        Icon(Icons.Default.Watch, contentDescription = stringResource(R.string.card_transfer_link), tint = MaterialTheme.colorScheme.primary)
                    }
                }
            },
        )
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
                modifier = Modifier.fillMaxWidth().padding(top = 10.dp),
            ) {
                Icon(Icons.Default.Refresh, contentDescription = null, tint = MultisportPalette.textTertiary, modifier = Modifier.size(12.dp))
                Text(stringResource(R.string.multisport_drag_to_refresh), style = MaterialTheme.typography.labelSmall, color = MultisportPalette.textTertiary)
            }

            if (snapshot == null) {
                MultisportCard {
                    EmptyState(
                        icon = Icons.Outlined.CreditCard,
                        title = stringResource(R.string.card_none_title),
                        description = stringResource(R.string.card_none_detail),
                    )
                }
            } else {
                MultisportCardArt(snapshot)

                // The one filled control on the page, and what it does follows
                // the card's state the way the code slot does in the other look.
                when {
                    facts.isCardOnWatch && !facts.needsCardSetup -> {
                        MultisportPill(stringResource(R.string.card_on_watch_title), icon = Icons.Default.Watch, enabled = false) {}
                        MultisportPill(stringResource(R.string.return_to_phone), icon = Icons.Default.Smartphone, filled = false, onClick = actions.onReturnToPhone)
                        content.lastWatchContact?.let {
                            Text(
                                stringResource(R.string.watch_last_checked_in, formatRelative(it)),
                                style = MaterialTheme.typography.labelSmall,
                                color = MultisportPalette.textSecondary,
                                modifier = Modifier.fillMaxWidth(),
                                textAlign = TextAlign.Center,
                            )
                        }
                    }
                    // Registered elsewhere has an undismissable sheet over
                    // it; the button underneath is only there to hold the page's shape.
                    facts.isRegisteredElsewhere -> MultisportPill(stringResource(R.string.setup_on_this_phone), enabled = false) {}
                    facts.needsCardSetup -> MultisportPill(stringResource(R.string.setup_on_this_phone), onClick = actions.onSetUp)
                    facts.isPhotoRejected -> {
                        MultisportPill(stringResource(R.string.multisport_generate_code), icon = Icons.Default.QrCode2, enabled = false) {}
                        MultisportRejectedNotice(facts.loginDeviceMode, actions)
                    }
                    code != null -> MultisportPill(stringResource(R.string.multisport_generate_code), icon = Icons.Default.QrCode2) { showCodePage = true }
                    else -> Box(Modifier.fillMaxWidth().height(52.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(modifier = Modifier.size(22.dp), strokeWidth = 2.dp)
                    }
                }

                if (showsCardDetails) {
                    MultisportProfileCard(
                        snapshot = snapshot,
                        providerId = facts.providerId,
                        accountId = facts.accountId,
                        avatarRevision = content.avatarRevision,
                        loginDeviceMode = facts.loginDeviceMode,
                        onChangePhoto = actions.onChangePhoto,
                    )
                    MultisportFactsCard(snapshot)
                }
            }

            StatusFooter(content.status)
            content.lastUpdatedMillis?.let {
                Text(
                    stringResource(R.string.card_updated_at, formatTime(it)),
                    style = MaterialTheme.typography.labelSmall,
                    color = MultisportPalette.textTertiary,
                    modifier = Modifier.fillMaxWidth(),
                    textAlign = TextAlign.Center,
                )
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    val currentCode = code
    if (showCodePage && currentCode != null && snapshot != null && !facts.isPhotoRejected && !facts.isRegisteredElsewhere) {
        MultisportCodePage(content, onClose = { showCodePage = false })
    }
}

/** The white strip the page name sits in, under the status bar. */
@Composable
private fun MultisportTitleBar(title: String, leading: @Composable () -> Unit = {}, trailing: @Composable () -> Unit = {}) {
    Surface(color = MaterialTheme.colorScheme.surface, shadowElevation = 0.dp, modifier = Modifier.fillMaxWidth()) {
        Box(Modifier.fillMaxWidth().height(52.dp)) {
            Box(Modifier.align(Alignment.CenterStart).padding(start = 4.dp)) { leading() }
            Text(
                title,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = MultisportPalette.text,
                modifier = Modifier.align(Alignment.Center),
            )
            Box(Modifier.align(Alignment.CenterEnd).padding(end = 4.dp)) { trailing() }
        }
    }
}

/** A white, rounded card on the pale ground - the one container the official app uses. */
@Composable
private fun MultisportCard(content: @Composable () -> Unit) {
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MultisportPalette.hairline),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Box(Modifier.padding(16.dp)) { content() }
    }
}

/**
 * The artwork, card-shaped and as wide as the page. A ring says the identity
 * is still being checked - amber while a photo waits for reception, red once
 * it has been turned down - the way the official app frames an unverified card.
 */
@Composable
private fun MultisportCardArt(snapshot: CardSnapshot) {
    val ring = when (snapshot.photoVerificationStatus) {
        PhotoVerificationStatus.UNVERIFIED, PhotoVerificationStatus.REVERIFICATION -> MultisportPalette.amber
        PhotoVerificationStatus.REJECTED -> MultisportPalette.red
        else -> null
    }
    val shape = RoundedCornerShape(16.dp)
    Box(
        Modifier
            .fillMaxWidth()
            .aspectRatio(1.586f)
            .clip(shape)
            .then(if (ring != null) Modifier.border(3.dp, ring, shape) else Modifier),
    ) {
        val art = snapshot.card.imageUrl
        if (art != null) {
            CachedRemoteImage(art, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop) { MultisportArtPlaceholder() }
        } else {
            MultisportArtPlaceholder()
        }
    }
}

@Composable
private fun MultisportArtPlaceholder() {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxSize()
            .background(Brush.linearGradient(listOf(MultisportPalette.blue, Color(0xFF1B3F8F)))),
    ) {
        Icon(Icons.Outlined.CreditCard, contentDescription = null, tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(40.dp))
    }
}

/**
 * The dark pill. Filled in near-black with white text for the page's one
 * action; outlined for a secondary one; greyed when it cannot be pressed.
 */
@Composable
internal fun MultisportPill(
    title: String,
    icon: ImageVector? = null,
    filled: Boolean = true,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val background = when {
        !enabled -> MaterialTheme.colorScheme.surfaceContainerHighest
        filled -> MultisportPalette.ink
        else -> Color.Transparent
    }
    val foreground = when {
        !enabled -> MultisportPalette.textTertiary
        filled -> Color.White
        else -> MultisportPalette.text
    }
    Row(
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .clip(CircleShape)
            .background(background)
            .then(if (!filled && enabled) Modifier.border(1.5.dp, MultisportPalette.ink, CircleShape) else Modifier)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 14.dp),
    ) {
        if (icon != null) Icon(icon, contentDescription = null, tint = foreground, modifier = Modifier.size(20.dp))
        Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = foreground)
    }
}

/** The rejected photo, explained under the dead button, with the way out. */
@Composable
private fun MultisportRejectedNotice(loginDeviceMode: LoginDeviceMode, actions: CardActions) {
    val picker = rememberPhotoPicker(onPicked = actions.onLocalPhoto, onError = {})
    MultisportCard {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.photo_rejected_overlay_title), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = MultisportPalette.red)
            Text(stringResource(R.string.photo_rejected_overlay_detail), style = MaterialTheme.typography.bodySmall, color = MultisportPalette.textSecondary)
            Text(
                stringResource(R.string.change_photo),
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.clickable {
                    // Copy mode never calls SubmitPhotoChange - see RejectedCode.
                    if (loginDeviceMode == LoginDeviceMode.COPY) picker.chooseFromLibrary() else actions.onChangePhoto()
                },
            )
        }
    }
}

/**
 * The holder. Name and plan on the left with the state chip under them; the
 * photo on the right wearing a badge that says what reception thinks of it.
 */
@Composable
private fun MultisportProfileCard(
    snapshot: CardSnapshot,
    providerId: String,
    accountId: String?,
    avatarRevision: Int,
    loginDeviceMode: LoginDeviceMode,
    onChangePhoto: () -> Unit,
) {
    val context = LocalContext.current
    val stored = remember(providerId, accountId, avatarRevision) { AvatarStore.load(context, providerId, accountId) }
    val verification = snapshot.photoVerificationStatus
    val badge: Pair<ImageVector, Color>? = when (verification) {
        PhotoVerificationStatus.VERIFIED -> Icons.Default.Check to MultisportPalette.teal
        PhotoVerificationStatus.UNVERIFIED, PhotoVerificationStatus.REVERIFICATION -> Icons.Default.HourglassEmpty to MultisportPalette.amber
        PhotoVerificationStatus.REJECTED -> Icons.Default.Close to MultisportPalette.red
        else -> null
    }
    val badgeLabel = when (verification) {
        PhotoVerificationStatus.VERIFIED -> stringResource(R.string.setup_verified)
        PhotoVerificationStatus.UNVERIFIED, PhotoVerificationStatus.REVERIFICATION -> stringResource(R.string.multisport_photo_pending)
        PhotoVerificationStatus.REJECTED -> stringResource(R.string.photo_notice_rejected)
        else -> null
    }
    val photoOpensChange = verification == PhotoVerificationStatus.REJECTED && loginDeviceMode != LoginDeviceMode.COPY

    MultisportCard {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                (snapshot.card.holderName ?: snapshot.member?.displayName)?.let {
                    Text(it, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = MultisportPalette.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                snapshot.card.planName?.let {
                    Text(it, style = MaterialTheme.typography.bodyMedium, color = MultisportPalette.textSecondary)
                }
                Spacer(Modifier.height(4.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    MultisportChip(statusLabel(snapshot.card.status), chipColor(snapshot.card.status))
                    if (snapshot.card.isVirtualOnly == true) MultisportChip(stringResource(R.string.card_virtual), MultisportPalette.blue)
                }
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Box(contentAlignment = Alignment.BottomEnd) {
                    Box(
                        Modifier
                            .size(72.dp)
                            .clip(CircleShape)
                            .border(1.dp, MultisportPalette.hairline, CircleShape)
                            .then(if (photoOpensChange) Modifier.clickable(onClick = onChangePhoto) else Modifier),
                    ) {
                        val photoUrl = snapshot.card.photoUrl
                        val fallback: @Composable () -> Unit = {
                            if (stored != null) {
                                Image(stored.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                            } else {
                                Icon(Icons.Default.AccountCircle, contentDescription = null, tint = MultisportPalette.textTertiary, modifier = Modifier.fillMaxSize())
                            }
                        }
                        if (photoUrl != null) {
                            CachedRemoteImage(photoUrl, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop, placeholder = fallback)
                        } else {
                            fallback()
                        }
                    }
                    if (badge != null) {
                        Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier
                                .size(22.dp)
                                .clip(CircleShape)
                                .background(MaterialTheme.colorScheme.surface)
                                .padding(2.dp)
                                .clip(CircleShape)
                                .background(badge.second),
                        ) {
                            Icon(badge.first, contentDescription = null, tint = Color.White, modifier = Modifier.size(12.dp))
                        }
                    }
                }
                if (badge != null && badgeLabel != null) {
                    Text(badgeLabel, style = MaterialTheme.typography.labelSmall, color = badge.second, fontWeight = FontWeight.Medium)
                }
            }
        }
    }
}

/** The teal "Active" chip, and its siblings. */
@Composable
private fun MultisportChip(text: String, color: Color) {
    Text(
        text,
        style = MaterialTheme.typography.labelMedium,
        fontWeight = FontWeight.SemiBold,
        color = color,
        modifier = Modifier
            .clip(CircleShape)
            .background(color.copy(alpha = 0.14f))
            .padding(horizontal = 10.dp, vertical = 4.dp),
    )
}

@Composable
private fun chipColor(status: CardStatus): Color = when (status) {
    CardStatus.ACTIVE -> MultisportPalette.teal
    CardStatus.SUSPENDED -> MultisportPalette.amber
    CardStatus.EXPIRED -> MultisportPalette.red
    CardStatus.UNKNOWN -> MultisportPalette.textSecondary
}

/** The card's facts, one icon row each, the way the official app lists them under the holder. */
@Composable
private fun MultisportFactsCard(snapshot: CardSnapshot) {
    val rows = buildList<Triple<ImageVector, String, String>> {
        snapshot.card.displayNumber?.let { add(Triple(Icons.Outlined.CreditCard, stringResource(R.string.multisport_card_number), it)) }
        snapshot.card.activatedAtMillis?.let { add(Triple(Icons.Outlined.EventAvailable, stringResource(R.string.multisport_active_since), formatDate(it))) }
        snapshot.card.validUntilMillis?.let { add(Triple(Icons.Outlined.CalendarMonth, stringResource(R.string.multisport_valid_until), formatDate(it))) }
        snapshot.usage?.let { add(Triple(Icons.Outlined.FitnessCenter, stringResource(R.string.multisport_visits_this_period), usageText(it))) }
    }
    if (rows.isEmpty()) return
    MultisportCard {
        Column {
            rows.forEachIndexed { index, (icon, label, value) ->
                if (index > 0) HorizontalDivider(color = MultisportPalette.hairline, modifier = Modifier.padding(vertical = 10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier.size(36.dp).clip(RoundedCornerShape(10.dp)).background(MultisportPalette.blueSoft),
                    ) {
                        Icon(icon, contentDescription = null, tint = MultisportPalette.blue, modifier = Modifier.size(18.dp))
                    }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(label, style = MaterialTheme.typography.labelMedium, color = MultisportPalette.textSecondary)
                        Text(
                            value,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Medium,
                            color = MultisportPalette.text,
                            fontFamily = if (label == stringResource(R.string.multisport_card_number)) FontFamily.Monospace else null,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun usageText(usage: UsageSummary): String {
    val allowed = usage.visitsAllowed
    return if (allowed != null) stringResource(R.string.usage_of, usage.visitsUsed, allowed)
    else stringResource(R.string.usage_visits, usage.visitsUsed)
}

/**
 * The QR on a page of its own, as the official app shows it: a white page,
 * the code large in the middle, the countdown under it and the holder's
 * name and number so the desk can match the face to the card.
 */
@Composable
private fun MultisportCodePage(content: CardContent, onClose: () -> Unit) {
    val code = content.code ?: return
    val snapshot = content.snapshot ?: return
    Dialog(
        onDismissRequest = onClose,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        Surface(color = MaterialTheme.colorScheme.surface, modifier = Modifier.fillMaxSize()) {
            Column(Modifier.fillMaxSize().statusBarsPadding()) {
                MultisportTitleBar(
                    title = stringResource(R.string.multisport_code_title),
                    leading = {
                        IconButton(onClick = onClose) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.common_done), tint = MultisportPalette.text)
                        }
                    },
                )
                Column(
                    Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                    Spacer(Modifier.height(24.dp))
                    CheckInCode(code, maxHeight = 340.dp)
                    CountdownLabel(
                        code = code,
                        refreshesEverySecond = content.facts.isLiveCode,
                        nextRefreshAtMillis = content.nextRefreshAtMillis,
                    )
                    Spacer(Modifier.height(8.dp))
                    (snapshot.card.holderName ?: snapshot.member?.displayName)?.let {
                        Text(it, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = MultisportPalette.text, textAlign = TextAlign.Center)
                    }
                    snapshot.card.displayNumber?.let {
                        Text(it, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace, color = MultisportPalette.textSecondary)
                    }
                    Spacer(Modifier.height(16.dp))
                    MultisportPill(stringResource(R.string.common_done), onClick = onClose)
                    Spacer(Modifier.height(24.dp))
                }
            }
        }
    }
}
