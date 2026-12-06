package app.openmultisport.android.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import app.openmultisport.android.AvatarStore
import app.openmultisport.android.CachedRemoteImage
import app.openmultisport.android.R
import app.openmultisport.android.cards.CardType
import app.openmultisport.android.cards.CardTypeBadge
import app.openmultisport.android.cards.CardTypes
import app.openmultisport.core.model.CardSnapshot
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.PhotoVerificationStatus

// A card's page wears its service's colours: each account card type may draw
// its own body for CardScreen, which keeps the state, the sheets, the
// brightness and the polling. This is MultiSport's - the twin of the iPhone
// app's MultisportCardBody.

/**
 * MultiSport's colours for its card page: the blue ground the service's own
 * code page stands on, and the lighter panels laid over it.
 */
object MultisportBrand {
    val blue = Color(0xFF3942AA)

    /** A panel on the blue: the same blue, a step lighter. */
    val panel = Color.White.copy(alpha = 0.16f)
    val textSecondary = Color.White.copy(alpha = 0.72f)

    /**
     * The arcs across the page's ground, as on the service's own pictures:
     * for each, its circle's centre (in widths and heights of the ground),
     * its diameter (in widths) and how strongly it is drawn. The twin of the
     * iPhone app's MultisportGround.
     */
    val arcs: List<FloatArray> = listOf(
        floatArrayOf(1.15f, 0.16f, 1.7f, 0.22f),
        floatArrayOf(-0.22f, 0.66f, 1.35f, 0.18f),
        floatArrayOf(0.85f, 1.22f, 2.2f, 0.16f),
    )

    /** The page: light on the blue, whatever the phone's own theme is. */
    val scheme = darkColorScheme(
        primary = Color.White,
        onPrimary = blue,
        background = blue,
        onBackground = Color.White,
        surface = blue,
        onSurface = Color.White,
        onSurfaceVariant = textSecondary,
        // The panel's colour made solid, for the pieces that fill with it.
        surfaceContainer = Color(0xFF5960B8),
        outlineVariant = Color.White.copy(alpha = 0.3f),
    )

    /** The white square the code stands on: dark on white, whatever the page is. */
    val codeScheme = lightColorScheme(
        primary = blue,
        onPrimary = Color.White,
        surface = Color.White,
        onSurface = Color(0xFF1C1B1F),
        onSurfaceVariant = Color(0xFF5F6070),
        surfaceContainer = Color.White,
    )
}

private val codeHeight = 270.dp

/**
 * MultiSport's card page: the member's photo and name at the top, then one
 * panel holding the card - its artwork and plan - over the code on a white
 * square, and the card number on a strip of its own underneath. All of it on
 * the service's blue, which MainActivity lays behind the page.
 *
 * The photo and the name come first because that is the order they are used
 * in at a desk: the face is matched to the person, then the code is read.
 */
@Composable
internal fun MultisportCardBody(content: CardContent, actions: CardActions) {
    val snapshot = content.snapshot
    val code = content.code
    val facts = content.facts
    val showsCardDetails = !facts.needsCardSetup || facts.isRegisteredElsewhere

    LightStatusBarIcons()
    MaterialTheme(colorScheme = MultisportBrand.scheme) {
        // Text with no colour of its own follows the content colour, which a
        // nested theme does not set.
        CompositionLocalProvider(LocalContentColor provides Color.White) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            CardPageBar(actions, tint = Color.White, title = CardTypes.account(facts.providerChoice))
            if (snapshot != null && (code != null || facts.needsCardSetup)) {
                if (showsCardDetails) Holder(snapshot, content, actions)
                CardPanel(snapshot, content, actions)
                if (showsCardDetails) {
                    NumberStrip(snapshot, content)
                    snapshot.usage?.let { UsageRow(it) }
                    val dates = listOfNotNull(
                        snapshot.card.activatedAtMillis?.let { stringResource(R.string.card_member_since, formatDate(it)) },
                        snapshot.card.validUntilMillis?.let { stringResource(R.string.card_valid_until, formatDate(it)) },
                    )
                    if (dates.isNotEmpty()) {
                        Text(
                            dates.joinToString(" · "),
                            style = MaterialTheme.typography.labelSmall,
                            color = MultisportBrand.textSecondary,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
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
                    color = MultisportBrand.textSecondary,
                    modifier = Modifier.fillMaxWidth(),
                    textAlign = TextAlign.Center,
                )
            }
            // Room for the card's own bar, which floats over the page's end.
            Spacer(Modifier.height(96.dp))
        }
        }
    }
}

/** A branded page's own bar: the way back to the wallet, and the card's page of Settings. */
@Composable
internal fun CardPageBar(
    actions: CardActions,
    tint: Color,
    /** The card type whose mark and name head the page, beside the way back. */
    title: CardType? = null,
    /** What stands beside the settings gear, on its inner side: Max Fitness's member. */
    beside: (@Composable () -> Unit)? = null,
    /** The colour of the card type's name beside the way back. */
    titleColor: Color = tint,
) {
    // The buttons' glyphs line up with the page's edges, not their touch targets.
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(top = 4.dp)) {
        actions.onBack?.let { back ->
            IconButton(onClick = back, modifier = Modifier.offset(x = (-12).dp)) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.tab_card), tint = tint)
            }
        }
        if (title != null) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.offset(x = (-8).dp)) {
                CardTypeBadge(title, 24.dp)
                Text(title.name(), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = titleColor)
            }
        }
        Spacer(Modifier.weight(1f))
        actions.defaultStar?.invoke(tint)
        beside?.invoke()
        IconButton(onClick = actions.onOpenSettings, modifier = Modifier.offset(x = 12.dp)) {
            Icon(Icons.Default.Settings, contentDescription = stringResource(R.string.card_settings), tint = tint)
        }
    }
}

/** Light icons in the status bar while a dark branded page is up; whatever was there before, after. */
@Composable
internal fun LightStatusBarIcons() {
    val context = LocalContext.current
    val view = LocalView.current
    DisposableEffect(Unit) {
        val controller = context.findActivity()?.window?.let { WindowCompat.getInsetsController(it, view) }
        val before = controller?.isAppearanceLightStatusBars
        controller?.isAppearanceLightStatusBars = false
        onDispose {
            if (before != null) controller.isAppearanceLightStatusBars = before
        }
    }
}

/**
 * The member's photo, a large rounded square, with what reception thinks of
 * it - a ring while the identity is still being checked or was turned down, a
 * small tick once it is verified - then the name, and the notice if any.
 */
@Composable
private fun Holder(snapshot: CardSnapshot, content: CardContent, actions: CardActions) {
    val context = LocalContext.current
    val facts = content.facts
    val stored = remember(facts.providerId, facts.accountId, content.avatarRevision) {
        AvatarStore.load(context, facts.providerId, facts.accountId)
    }
    val status = snapshot.photoVerificationStatus
    val notice = photoNotice(status, facts.loginDeviceMode)
    val rejected = status == PhotoVerificationStatus.REJECTED
    // The ring and the notice share a colour; black reads on the amber, white on the red.
    val alert = if (rejected) MultisportPalette.red else MultisportPalette.amber
    val shape = RoundedCornerShape(30.dp)

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Box(contentAlignment = Alignment.BottomEnd) {
            Box(
                Modifier
                    .size(128.dp)
                    .clip(shape)
                    .background(MultisportBrand.panel)
                    .then(if (notice != null) Modifier.border(4.dp, alert, shape) else Modifier),
                contentAlignment = Alignment.Center,
            ) {
                val photoUrl = snapshot.card.photoUrl
                val fallback: @Composable () -> Unit = {
                    if (stored != null) {
                        Image(stored.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                    } else {
                        Icon(Icons.Default.Person, contentDescription = null, tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(64.dp))
                    }
                }
                if (photoUrl != null) {
                    CachedRemoteImage(photoUrl, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop, placeholder = fallback)
                } else {
                    fallback()
                }
            }
            if (status == PhotoVerificationStatus.VERIFIED) {
                Icon(
                    Icons.Default.CheckCircle,
                    contentDescription = null,
                    tint = Tone.green,
                    modifier = Modifier.offset(x = 6.dp, y = 6.dp).size(28.dp).background(Color.White, CircleShape),
                )
            }
        }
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
        if (notice != null) {
            val onAlert = if (rejected) Color.White else Color.Black
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(2.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(alert)
                    .then(if (notice.opensPhotoChange) Modifier.clickable(onClick = actions.onChangePhoto) else Modifier)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            ) {
                Text(notice.text, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = onAlert, textAlign = TextAlign.Center)
                Text(notice.detail, style = MaterialTheme.typography.bodySmall, color = onAlert.copy(alpha = 0.9f), textAlign = TextAlign.Center)
            }
        }
    }
}

/**
 * The card - artwork, plan, state - as the head of the panel, and the code on
 * its white square as the rest of it.
 */
@Composable
private fun CardPanel(snapshot: CardSnapshot, content: CardContent, actions: CardActions) {
    val facts = content.facts
    val code = content.code
    val panelShape = RoundedCornerShape(26.dp)
    Column(Modifier.fillMaxWidth().clip(panelShape).background(MultisportBrand.panel)) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp),
        ) {
            // Where the wallet's card flies to when it opens.
            Box(Modifier.width(66.dp).height(42.dp).cardAnchor(6.dp).clip(RoundedCornerShape(6.dp))) {
                val art = snapshot.card.imageUrl
                // The service sends no picture; the app may carry one.
                val bundled = CardTypes.account(facts.providerChoice).artRes
                if (art != null) {
                    CachedRemoteImage(art, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop) { ThumbnailPlaceholder() }
                } else if (bundled != null) {
                    Image(painterResource(bundled), contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                } else {
                    ThumbnailPlaceholder()
                }
            }
            Text(
                snapshot.card.planName.orEmpty(),
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Medium,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (snapshot.card.isVirtualOnly == true) Chip(stringResource(R.string.card_virtual), Color.White.copy(alpha = 0.2f), Color.White)
            when (snapshot.card.status) {
                CardStatus.SUSPENDED -> Chip(statusLabel(snapshot.card.status), MultisportPalette.amber, Color.Black)
                CardStatus.EXPIRED -> Chip(statusLabel(snapshot.card.status), MultisportPalette.red, Color.White)
                else -> Chip(statusLabel(snapshot.card.status), Color.White.copy(alpha = 0.2f), Color.White)
            }
        }

        // The square is white whatever the page around it is, and what
        // stands on it is dark on white.
        MaterialTheme(colorScheme = MultisportBrand.codeScheme) {
            CompositionLocalProvider(LocalContentColor provides MultisportBrand.codeScheme.onSurface) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(panelShape)
                    .background(Color.White)
                    .padding(18.dp)
                    .heightIn(min = codeHeight),
            ) {
                when {
                    // Registered elsewhere is checked first: there is a code,
                    // it just is not this device's to use, so it is shown
                    // blurred rather than replaced.
                    facts.isRegisteredElsewhere && code != null -> BlurredCode(code)
                    facts.needsCardSetup -> SetupPanel(facts.isRegisteredElsewhere, onSetUp = actions.onSetUp)
                    facts.isPhotoRejected && code != null -> RejectedCode(
                        code = code,
                        loginDeviceMode = facts.loginDeviceMode,
                        onChangePhoto = actions.onChangePhoto,
                        onLocalPhoto = actions.onLocalPhoto,
                    )
                    code != null -> CheckInCode(code, maxHeight = codeHeight)
                }
            }
            }
        }
    }
}

@Composable
private fun ThumbnailPlaceholder() {
    Box(Modifier.fillMaxSize().background(Color.White.copy(alpha = 0.3f)), contentAlignment = Alignment.Center) {
        Icon(Icons.Default.CreditCard, contentDescription = null, tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.size(18.dp))
    }
}

@Composable
private fun Chip(text: String, fill: Color, onFill: Color) {
    Text(
        text,
        style = MaterialTheme.typography.labelMedium,
        fontWeight = FontWeight.SemiBold,
        color = onFill,
        modifier = Modifier.clip(CircleShape).background(fill).padding(horizontal = 10.dp, vertical = 4.dp),
    )
}

/**
 * What the code is doing on the left - counting down, waiting to be set up -
 * and the card's number on the right, large enough to read out.
 */
@Composable
private fun NumberStrip(snapshot: CardSnapshot, content: CardContent) {
    val facts = content.facts
    val code = content.code
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(MultisportBrand.panel)
            .heightIn(min = 54.dp)
            .padding(horizontal = 18.dp, vertical = 8.dp),
    ) {
        Box(Modifier.weight(1f)) {
            when {
                facts.needsCardSetup -> SetupLabel(facts.isRegisteredElsewhere)
                // Nothing: the blur says the code is not usable.
                facts.isPhotoRejected -> Unit
                code != null && !(facts.isLiveCode && !code.isStale) ->
                    CountdownLabel(code, refreshesEverySecond = facts.isLiveCode, nextRefreshAtMillis = content.nextRefreshAtMillis)
                // A live code says nothing about itself - it just keeps
                // turning - so the strip names what stands on its other end.
                else -> Text(stringResource(R.string.multisport_card_number), style = MaterialTheme.typography.bodySmall, color = MultisportBrand.textSecondary)
            }
        }
        snapshot.card.displayNumber?.let {
            Text(it, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold, color = Color.White, maxLines = 1)
        }
    }
}
