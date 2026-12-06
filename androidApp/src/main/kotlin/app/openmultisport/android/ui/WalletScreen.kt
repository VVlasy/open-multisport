package app.openmultisport.android.ui

import app.openmultisport.android.ProviderChoice
import app.openmultisport.android.cards.CardOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.geometry.Rect
import app.openmultisport.android.cards.CardTypes
import app.openmultisport.android.cards.CardType
import app.openmultisport.android.cards.CardTypeBadge
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.draw.alpha
import androidx.compose.material.icons.filled.DirectionsRun
import androidx.compose.ui.unit.Dp
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.border
import app.openmultisport.android.CachedRemoteImage
import androidx.compose.ui.layout.ContentScale
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AddAPhoto
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Keyboard
import androidx.compose.material.icons.filled.Login
import androidx.compose.material.icons.filled.QrCode2
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.R
import app.openmultisport.core.cards.LocalCard
import app.openmultisport.core.model.Card
import app.openmultisport.core.model.CardStatus
import app.openmultisport.core.model.Symbology
import app.openmultisport.core.render.BarcodeRenderer

/** How a card can be added. The chooser offers these; the root acts on the choice. */
enum class AddCardChoice { SCAN, MANUAL, MEMBERSHIP }

/**
 * The wallet: every card on this phone, one tile each.
 *
 * The membership card - the one a provider account supplies, with its live
 * code, its photo and its custody rules - is a tile like any other here. The
 * rest are the person's own cards: a name and a fixed code, scanned or typed
 * in. The screen does not know which gym any of them opens, and that is the
 * point: the app is a wallet, and a provider is one thing that can be in it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WalletScreen(
    viewModel: CardViewModel,
    /** A tile tapped, by its key, with its bounds in the window: the card flies out of it. */
    onOpen: (String, Rect) -> Unit,
    onAdd: () -> Unit,
    /**
     * The card open over the wallet, by its tile key, and how far open it is
     * (0 to 1): the rest of the stack slides down off the screen with it, and
     * its own tile stays empty, since the card itself is in the air or on its page.
     */
    openKey: String? = null,
    openProgress: () -> Float = { 0f },
    /** Each tile's bounds in the window, as it moves: a closing card flies home to it. */
    onTileBounds: (String, Rect) -> Unit = { _, _ -> },
) {
    val isSignedIn by viewModel.isSignedIn.collectAsStateWithLifecycle()
    val localCards by viewModel.localCards.collectAsStateWithLifecycle()

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        AppMark(size = 24.dp)
                        Text(stringResource(R.string.app_title))
                    }
                },
            )
        },
        floatingActionButton = {
            FloatingActionButton(onClick = onAdd) {
                Icon(Icons.Default.Add, contentDescription = stringResource(R.string.wallet_add_card))
            }
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            val tiles = rememberWalletTiles(viewModel)
            if (tiles.isNotEmpty()) {
                CardStack(tiles, openKey, openProgress, onOpen, onTileBounds)
            }
            if (!isSignedIn && localCards.isEmpty()) {
                EmptyState(
                    icon = Icons.Default.CreditCard,
                    title = stringResource(R.string.wallet_empty_title),
                    description = stringResource(R.string.wallet_empty_detail),
                    action = { Button(onClick = onAdd) { Text(stringResource(R.string.wallet_add_card)) } },
                )
            }
            Spacer(Modifier.height(72.dp))
        }
    }
}

/**
 * The first screen of a fresh install: nothing in the wallet yet. One
 * button, and Settings reachable for the language.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WelcomeScreen(onAdd: () -> Unit, onOpenSettings: () -> Unit) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = {},
                actions = {
                    IconButton(onClick = onOpenSettings) {
                        Icon(Icons.Default.Settings, contentDescription = stringResource(R.string.tab_settings))
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Spacer(Modifier.height(40.dp))
            AppMark(size = 76.dp)
            Text(stringResource(R.string.app_title), style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
            Text(
                stringResource(R.string.welcome_tagline),
                style = MaterialTheme.typography.bodyLarge,
                color = Tone.secondary,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            )
            Spacer(Modifier.height(20.dp))
            Button(onClick = onAdd, modifier = Modifier.fillMaxWidth().height(50.dp)) {
                Icon(Icons.Default.Add, contentDescription = null)
                Spacer(Modifier.size(6.dp))
                Text(stringResource(R.string.wallet_add_card), style = MaterialTheme.typography.titleMedium)
            }
            Text(
                stringResource(R.string.wallet_empty_detail),
                style = MaterialTheme.typography.bodySmall,
                color = Tone.secondary,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            )
        }
    }
}

/**
 * The three ways in. The membership option names the provider, because the
 * person has to know which account to sign in with - and says in the same
 * breath that this app is not that provider's.
 */
@Composable
fun AddCardChooser(
    types: List<CardType>,
    /** Whether that type's card is already in the wallet: one account per service. */
    isInWallet: (CardType) -> Boolean,
    onChoose: (AddCardChoice) -> Unit,
    onDismiss: () -> Unit,
    /** An account card of that service: sign in to it. */
    onChooseAccount: (ProviderChoice) -> Unit = { onChoose(AddCardChoice.MEMBERSHIP) },
) {
    // The kinds of card the registry knows, by name - see CardTypes - each
    // with its own way in. The static type ("Other card") leads one step
    // further, to reading the code off a photo or typing it in.
    var showOther by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(if (showOther) R.string.add_card_other else R.string.add_card_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (showOther) {
                    ChoiceCard(
                        Icons.Default.AddAPhoto,
                        stringResource(R.string.add_card_scan),
                        stringResource(R.string.add_card_scan_detail),
                    ) { onChoose(AddCardChoice.SCAN) }
                    ChoiceCard(
                        Icons.Default.Keyboard,
                        stringResource(R.string.add_card_manual),
                        stringResource(R.string.add_card_manual_detail),
                    ) { onChoose(AddCardChoice.MANUAL) }
                } else {
                    types.forEach { type ->
                        val name = type.name()
                        val origin = type.origin
                        if (origin is CardOrigin.Account) {
                            val added = isInWallet(type)
                            ChoiceCard(
                                type,
                                name,
                                if (added) stringResource(R.string.add_card_already_added)
                                else stringResource(R.string.add_card_membership_detail, name),
                                enabled = !added,
                            ) { onChooseAccount(origin.provider) }
                        } else {
                            ChoiceCard(type, name, stringResource(R.string.add_card_other_detail)) { showOther = true }
                        }
                    }
                    types.filter { it.isAccount }.forEach { type ->
                        Text(
                            stringResource(R.string.add_card_membership_disclaimer, stringResource(R.string.app_title), type.name()),
                            style = MaterialTheme.typography.bodySmall,
                            color = Tone.secondary,
                            modifier = Modifier.padding(top = 4.dp),
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { if (showOther) showOther = false else onDismiss() }) {
                Text(stringResource(R.string.common_cancel))
            }
        },
    )
}

@Composable
private fun ChoiceCard(type: CardType, title: String, detail: String, enabled: Boolean = true, onClick: () -> Unit) =
    ChoiceCard({ CardTypeBadge(type, 36.dp) }, title, detail, enabled, onClick)

@Composable
private fun ChoiceCard(icon: ImageVector, title: String, detail: String, enabled: Boolean = true, onClick: () -> Unit) =
    ChoiceCard({ Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(24.dp)) }, title, detail, enabled, onClick)

@Composable
private fun ChoiceCard(leading: @Composable () -> Unit, title: String, detail: String, enabled: Boolean, onClick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .alpha(if (enabled) 1f else 0.45f)
            .padding(vertical = 10.dp, horizontal = 4.dp),
    ) {
        leading()
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
            Text(detail, style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
        }
    }
}

/**
 * One card's face, as the wallet stacks it and as its own page shows it at
 * the top: the same picture in both places, so opening a card is the card
 * itself moving from one to the other.
 */
data class WalletTile(
    val key: String,
    val colour: Color,
    val icon: ImageVector,
    val title: String,
    val subtitle: String,
    val trailing: String?,
    val artUrl: String? = null,
    /** The bundled picture, for a service that sends none. */
    @androidx.annotation.DrawableRes val artRes: Int? = null,
    val plan: String? = null,
)

/**
 * The wallet's cards, account cards first, then the static ones - each typed
 * by the card registry (CardTypes), so the wallet draws tiles without knowing
 * which services exist.
 */
@Composable
fun rememberWalletTiles(viewModel: CardViewModel): List<WalletTile> {
    val isSignedIn by viewModel.isSignedIn.collectAsStateWithLifecycle()
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    val localCards by viewModel.localCards.collectAsStateWithLifecycle()
    val otherAccounts by viewModel.otherAccounts.collectAsStateWithLifecycle()
    return buildList {
        // Every account signed in, in the registry's order - the live one with
        // its live card, the others with the card they last showed.
        ProviderChoice.entries.forEach { provider ->
            if (provider == facts.providerChoice) {
                if (isSignedIn) add(accountTile(provider, snapshot?.card, setupNeeded = facts.needsCardSetup))
            } else if (provider in otherAccounts) {
                add(accountTile(provider, otherAccounts[provider]?.card, setupNeeded = false))
            }
        }
        localCards.forEach { card ->
            add(
                WalletTile(
                    key = card.id,
                    colour = card.tileColour,
                    icon = if (BarcodeRenderer.isLinear(card.symbology)) Icons.Default.CreditCard else Icons.Default.QrCode2,
                    title = card.name,
                    subtitle = card.note.ifBlank { symbologyLabel(card.symbology) },
                    trailing = null,
                ),
            )
        }
    }
}

/** An account card's tile: the provider's own art when it sends one, else the bundled one. */
@Composable
private fun accountTile(provider: ProviderChoice, card: Card?, setupNeeded: Boolean): WalletTile {
    val type = CardTypes.account(provider)
    return WalletTile(
        key = type.id,
        colour = MaterialTheme.colorScheme.primary,
        icon = type.icon,
        // The provider's own card art, downloaded with the card: the tile
        // wears the card it opens.
        artUrl = card?.imageUrl,
        artRes = type.artRes.takeIf { card?.imageUrl == null },
        title = card?.holderName?.takeIf { it.isNotBlank() } ?: stringResource(R.string.wallet_membership_card),
        subtitle = listOfNotNull(type.name(), card?.planName?.takeIf { it.isNotBlank() }).joinToString(" · "),
        // The art already says which card it is, so its face names the plan alone.
        plan = card?.planName?.takeIf { it.isNotBlank() },
        trailing = when {
            setupNeeded -> stringResource(R.string.setup_chip_not_set_up)
            card == null -> null
            else -> when (card.status) {
                CardStatus.ACTIVE -> stringResource(R.string.status_active)
                CardStatus.SUSPENDED -> stringResource(R.string.status_suspended)
                CardStatus.EXPIRED -> stringResource(R.string.status_expired)
                CardStatus.UNKNOWN -> null
            }
        },
    )
}

/**
 * The cards, one under the other. When they all fit on the screen each is
 * shown whole, a gap apart; when they do not, they fan the way a wallet app
 * fans them, each overlapping the one above so only its top strip shows and
 * the last one whole. Tapping any card opens it.
 */
@Composable
private fun CardStack(
    tiles: List<WalletTile>,
    openKey: String?,
    openProgress: () -> Float,
    onOpen: (String, Rect) -> Unit,
    onTileBounds: (String, Rect) -> Unit,
) {
    val screen = LocalConfiguration.current
    // Opening a card clears the way the Wallet app does: the tapped card stays
    // where it is to grow out of, and every other card slides down off the
    // bottom of the screen, nearest first; closing brings them back up as the
    // card shrinks into its place. Moved in the draw phase, off the zoom's own
    // progress, so the stack and the card are one motion.
    val screenHeight = with(LocalDensity.current) { LocalConfiguration.current.screenHeightDp.dp.toPx() }
    val openIndex = tiles.indexOfFirst { it.key == openKey }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        // A card is as tall as its width makes it - see CARD_ASPECT.
        val cardHeight = maxWidth / CARD_ASPECT
        val step = stackStep(tiles.size, maxWidth, screen.screenHeightDp.dp)
        Box(Modifier.fillMaxWidth().height(cardHeight + step * (tiles.size - 1))) {
            tiles.forEachIndexed { index, tile ->
                key(tile.key) {
                    val away = openIndex >= 0 && index != openIndex
                    // Each card a beat behind the one nearer the opened card.
                    val lag = 0.06f * (kotlin.math.abs(index - openIndex) - 1).coerceAtLeast(0)
                    WalletCard(
                        tile = tile,
                        height = cardHeight,
                        onClick = { onOpen(tile.key, it) },
                        onBounds = { onTileBounds(tile.key, it) },
                        modifier = Modifier
                            .offset(y = step * index)
                            .graphicsLayer {
                                if (index == openIndex) alpha = 0f
                                if (away) {
                                    val p = ((openProgress() - lag) / (1f - lag)).coerceIn(0f, 1f)
                                    translationY = screenHeight * p
                                }
                            },
                    )
                }
            }
        }
    }
}

/** How far down a fanned card sits from the one before: the strip that shows. */
private val STACK_PEEK = 76.dp
/** The space between two cards shown whole. */
private val STACK_GAP = 14.dp

/**
 * How far down each card in the wallet sits from the one before: a whole card
 * and a gap when every card fits on the screen above the bottom bar, else the
 * fan's strip.
 */
fun stackStep(count: Int, width: Dp, screenHeight: Dp): Dp {
    val cardHeight = width / CARD_ASPECT
    // The screen less the status bar, the wallet's bar and the bottom bar.
    val room = screenHeight - 300.dp
    val whole = cardHeight * count + STACK_GAP * (count - 1).coerceAtLeast(0)
    return if (whole <= room) cardHeight + STACK_GAP else STACK_PEEK
}

/** The part of the card at [index] that shows in its place in the wallet: null when it shows whole. */
fun stackStripAtHome(index: Int, count: Int, width: Dp, screenHeight: Dp): Dp? {
    if (index >= count - 1) return null
    val step = stackStep(count, width, screenHeight)
    return if (step >= width / CARD_ASPECT) null else step
}

/**
 * ID-1, the size of a bank card - 85.60 by 53.98 mm. The provider's card art
 * is drawn to it, so anything else either crops it or stretches it.
 */
const val CARD_ASPECT = 85.60f / 53.98f

/** The card's corners, in the stack and on its page alike. */
val CARD_CORNER = 14.dp

/** A tile in the stack: the card's face, tappable, with a shadow under it. */
@Composable
private fun WalletCard(tile: WalletTile, height: Dp, onClick: (Rect) -> Unit, onBounds: (Rect) -> Unit, modifier: Modifier = Modifier) {
    var bounds by remember { mutableStateOf(Rect.Zero) }
    WalletCardFace(
        tile,
        modifier = modifier
            .fillMaxWidth()
            .height(height)
            .onGloballyPositioned { bounds = it.boundsInWindow(); onBounds(bounds) }
            .clickable { onClick(bounds) },
        elevation = 6.dp,
    )
}

/**
 * A card drawn the size of a card - it fills whatever size it is given, which
 * is ID-1 wherever it appears. The name and glyph sit in the top strip, the
 * only part that stays visible under the next card down; what is below the
 * strip is seen only on the last card, so it carries nothing that matters.
 * [textAlpha] fades the words, for a page that shows the bare art.
 */
@Composable
fun WalletCardFace(
    tile: WalletTile,
    modifier: Modifier = Modifier,
    elevation: Dp = 0.dp,
    textAlpha: () -> Float = { 1f },
    corner: Dp = CARD_CORNER,
) {
    val top = tile.colour
    val bottom = lerp(tile.colour, Color.Black, 0.28f)
    Surface(
        shape = RoundedCornerShape(corner),
        color = Color.Transparent,
        contentColor = Color.White,
        shadowElevation = elevation,
        modifier = modifier,
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Brush.verticalGradient(listOf(top, bottom)))
                // A hairline round the edge, so a black card keeps its shape
                // on a dark wallet. It goes with the words as the card flies
                // to its page.
                .drawWithContent {
                    drawContent()
                    val line = 1.dp.toPx()
                    drawRoundRect(
                        color = Color.White.copy(alpha = 0.14f * textAlpha()),
                        topLeft = Offset(line / 2, line / 2),
                        size = Size(size.width - line, size.height - line),
                        cornerRadius = CornerRadius(corner.toPx() - line / 2),
                        style = Stroke(line),
                    )
                },
        ) {
            if (tile.artUrl != null || tile.artRes != null) {
                // The provider's card picture across the whole card, the way
                // the card itself looks. A shade top and bottom keeps the white
                // name and plan readable on any artwork.
                if (tile.artRes != null) {
                    androidx.compose.foundation.Image(
                        androidx.compose.ui.res.painterResource(tile.artRes),
                        contentDescription = null,
                        modifier = Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop,
                    )
                } else if (tile.artUrl != null) {
                    CachedRemoteImage(
                        tile.artUrl,
                        contentDescription = null,
                        modifier = Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop,
                    ) {}
                }
                Box(
                    Modifier.fillMaxSize().graphicsLayer { alpha = textAlpha() }.background(
                        Brush.verticalGradient(
                            0.45f to Color.Transparent,
                            1f to Color.Black.copy(alpha = 0.6f),
                        ),
                    ),
                )
                // The art says which card it is, so the words sit where a
                // printed card has them: the holder bottom left with the plan
                // under it, the status on the right, lifted a little off the edge.
                Row(
                    Modifier.fillMaxSize().graphicsLayer { alpha = textAlpha() }.padding(start = 20.dp, end = 20.dp, top = 18.dp, bottom = 28.dp),
                    verticalAlignment = Alignment.Bottom,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(
                            tile.title,
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        // The art already names the service, so the plan alone,
                        // or nothing: "Max Fitness" under Max Fitness's logo
                        // said it twice.
                        tile.plan?.let {
                            Text(
                                it,
                                style = MaterialTheme.typography.bodyMedium,
                                color = Color.White.copy(alpha = 0.9f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    if (tile.trailing != null) {
                        Text(
                            tile.trailing,
                            style = MaterialTheme.typography.labelSmall,
                            modifier = Modifier
                                .clip(RoundedCornerShape(50))
                                .background(Color.White.copy(alpha = 0.22f))
                                .padding(horizontal = 8.dp, vertical = 3.dp),
                        )
                    }
                }
                return@Box
            }
        Column(
            Modifier
                .fillMaxSize()
                .graphicsLayer { alpha = textAlpha() }
                .padding(horizontal = 20.dp, vertical = 18.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                val glyph: @Composable () -> Unit = {
                    Box(
                        Modifier.size(40.dp).clip(RoundedCornerShape(10.dp)).background(Color.White.copy(alpha = 0.18f)),
                        contentAlignment = Alignment.Center,
                    ) { Icon(tile.icon, contentDescription = null, modifier = Modifier.size(24.dp)) }
                }
                glyph()
                Text(
                    tile.title,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (tile.trailing != null) {
                    Text(
                        tile.trailing,
                        style = MaterialTheme.typography.labelSmall,
                        color = Color.White.copy(alpha = 0.9f),
                        modifier = Modifier
                            .clip(RoundedCornerShape(50))
                            .background(Color.White.copy(alpha = 0.18f))
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    )
                }
            }
            Row(verticalAlignment = Alignment.Bottom) {
                Text(
                    tile.subtitle,
                    style = MaterialTheme.typography.bodyMedium,
                    color = Color.White.copy(alpha = 0.85f),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Icon(
                    Icons.Default.QrCode2,
                    contentDescription = null,
                    tint = Color.White.copy(alpha = 0.35f),
                    modifier = Modifier.size(28.dp),
                )
            }
        }
        }
    }
}

/** A local card's tile colour, from its `RRGGBB`. */
val LocalCard.tileColour: Color
    get() = Color(0xFF000000L or colorHex.toLong(16))

@Composable
fun symbologyLabel(symbology: Symbology): String = when (symbology) {
    Symbology.QR -> stringResource(R.string.card_type_qr)
    Symbology.CODE_128 -> stringResource(R.string.card_type_code128)
    Symbology.EAN_13 -> stringResource(R.string.card_type_ean13)
    Symbology.PDF_417 -> stringResource(R.string.card_type_pdf417)
    Symbology.AZTEC -> stringResource(R.string.card_type_aztec)
    Symbology.DATA_MATRIX -> stringResource(R.string.card_type_datamatrix)
    Symbology.TEXT -> stringResource(R.string.card_type_text)
}
