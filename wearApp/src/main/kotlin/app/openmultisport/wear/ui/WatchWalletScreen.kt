package app.openmultisport.wear.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.wear.compose.foundation.BasicSwipeToDismissBox
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.foundation.rememberSwipeToDismissBoxState
import androidx.wear.compose.material3.AppScaffold
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.ButtonDefaults
import androidx.wear.compose.material3.ListHeader
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import androidx.wear.compose.material3.TimeText
import app.openmultisport.core.cards.LocalCard
import app.openmultisport.wear.R
import app.openmultisport.wear.WatchCardModel
import app.openmultisport.wear.WatchWallet
import app.openmultisport.wear.WearState

/**
 * The whole wallet on the wrist, the twin of the Apple watch's
 * `WatchWalletScreen`.
 *
 * With only the account card there is nothing to choose, so the card screen
 * is the whole app, as before. With the person's own cards too, the watch
 * opens on the default card chosen on the phone, and a swipe to the right -
 * the watch's own back gesture - goes to the list of every card.
 */
@Composable
fun WatchWalletScreen(model: WatchCardModel) {
    val context = LocalContext.current
    val revision by WearState.revision.collectAsStateWithLifecycle()
    val wallet = remember(revision) { WatchWallet.load(context) }
    val state by model.state.collectAsStateWithLifecycle()
    val hasAccount = state.snapshot != null && !state.isSignedOut

    if (wallet.cards.isEmpty()) {
        WatchCardScreen(model)
        return
    }

    val accountId = wallet.accountType
    val entryIds = (if (hasAccount) listOf(accountId) else emptyList()) + wallet.cards.map { it.id }
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    var openedDefault by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (!openedDefault) {
            openedDefault = true
            open = wallet.resolveDefault(entryIds)
        }
    }
    // A card deleted on the phone goes from under the screen showing it.
    LaunchedEffect(entryIds) {
        if (open != null && open !in entryIds) open = null
    }

    @Composable
    fun Card(id: String) {
        val local = wallet.cards.firstOrNull { it.id == id }
        when {
            local != null -> WatchLocalCardScreen(local)
            id == accountId && hasAccount -> WatchCardScreen(model)
            else -> WatchWalletList(wallet, hasAccount, state.snapshot?.card?.planName, onOpen = { open = it })
        }
    }

    val current = open
    if (current == null || entryIds.size == 1) {
        // One card is the whole wallet: no list to go back to.
        if (entryIds.size == 1) Card(entryIds.first())
        else WatchWalletList(wallet, hasAccount, state.snapshot?.card?.planName, onOpen = { open = it })
        return
    }

    BackHandler { open = null }
    val swipeState = rememberSwipeToDismissBoxState()
    BasicSwipeToDismissBox(
        onDismissed = { open = null },
        state = swipeState,
        backgroundKey = "list",
        contentKey = current,
    ) { isBackground ->
        if (isBackground) WatchWalletList(wallet, hasAccount, state.snapshot?.card?.planName, onOpen = {})
        else Card(current)
    }
}

@Composable
private fun WatchWalletList(
    wallet: WatchWallet,
    hasAccount: Boolean,
    plan: String?,
    onOpen: (String) -> Unit,
) {
    val listState = rememberScalingLazyListState()
    AppScaffold(timeText = { TimeText() }) {
        ScreenScaffold(scrollState = listState) { padding ->
            ScalingLazyColumn(
                state = listState,
                contentPadding = padding,
                modifier = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background),
            ) {
                item { ListHeader { Text(stringResource(R.string.wallet_title)) } }
                if (hasAccount) {
                    item {
                        WalletButton(
                            title = wallet.accountName,
                            detail = plan,
                            colour = MaterialTheme.colorScheme.primary,
                        ) { onOpen(wallet.accountType) }
                    }
                }
                wallet.cards.forEach { card ->
                    item {
                        WalletButton(
                            title = card.name,
                            detail = card.note.takeIf { it.isNotBlank() },
                            colour = card.colour,
                        ) { onOpen(card.id) }
                    }
                }
            }
        }
    }
}

@Composable
private fun WalletButton(title: String, detail: String?, colour: Color, onClick: () -> Unit) {
    Button(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        colors = ButtonDefaults.filledTonalButtonColors(),
        icon = { Box(Modifier.size(14.dp).background(colour, CircleShape)) },
        secondaryLabel = detail?.let { { Text(it, maxLines = 1, overflow = TextOverflow.Ellipsis) } },
        label = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
    )
}

/** A card the person added on the phone: its name and its fixed code, as large as the screen takes. */
@Composable
private fun WatchLocalCardScreen(card: LocalCard) {
    val scroll = rememberScrollState()
    AppScaffold(timeText = { TimeText() }) {
        ScreenScaffold(scrollState = scroll) { padding ->
            Column(
                Modifier
                    .fillMaxSize()
                    .background(MaterialTheme.colorScheme.background)
                    .verticalScroll(scroll)
                    .padding(padding)
                    .padding(horizontal = 8.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically),
            ) {
                Text(
                    card.name,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                WearCode(card.render())
                if (card.note.isNotBlank()) {
                    Text(
                        card.note,
                        style = MaterialTheme.typography.bodySmall,
                        textAlign = TextAlign.Center,
                        maxLines = 2,
                    )
                }
            }
        }
    }
}

private val LocalCard.colour: Color
    get() = runCatching { Color(0xFF000000 or colorHex.toLong(16)) }.getOrDefault(Color.Gray)
