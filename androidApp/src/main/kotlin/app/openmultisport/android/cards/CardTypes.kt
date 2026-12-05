package app.openmultisport.android.cards

import androidx.annotation.StringRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DirectionsRun
import androidx.compose.material.icons.filled.QrCode2
import androidx.compose.material.icons.filled.Science
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import app.openmultisport.android.ProviderChoice
import app.openmultisport.android.R

/** How a kind of card gets into the wallet, and so what it can do there. */
sealed interface CardOrigin {
    /**
     * An account with a service: signed in to, its card comes from the
     * service's server with a live code, a photo and a plan, and the watch
     * mirrors it. Backed by a `SportsProvider` in the shared Kotlin core;
     * [provider] says which one.
     */
    data class Account(val provider: ProviderChoice) : CardOrigin

    /**
     * A code printed on a card, added by the person - read off a photo or
     * typed in - and kept on the device. Fixed, so it never needs a network.
     */
    data object StaticCode : CardOrigin
}

/**
 * One kind of card the wallet knows.
 *
 * The card system's single list of what it can hold. The wallet and Add a
 * card ask this registry what exists and how to show it, rather than knowing
 * about MultiSport by name - so another service is another [CardType] here
 * (and, for an account, its `SportsProvider` adapter in the shared core), not
 * edits across screens. The iPhone app has the same registry, with the same
 * ids, in `iosApp/Shared/CardTypes.swift`.
 */
data class CardType(
    /** Stable: stored for the default card and sent to the watch. */
    val id: String,
    /** A brand name, shown as it is; or null, and [nameRes] is translated. */
    val brandName: String?,
    @StringRes val nameRes: Int?,
    /** A placeholder until the type has an icon of its own. */
    val icon: ImageVector,
    val origin: CardOrigin,
) {
    val isAccount: Boolean get() = origin is CardOrigin.Account

    @Composable
    fun name(): String = brandName ?: stringResource(nameRes!!)
}

object CardTypes {
    val MULTISPORT = CardType("multisport", "MultiSport", null, Icons.Default.DirectionsRun, CardOrigin.Account(ProviderChoice.MULTISPORT))

    /** The developer backend, standing in for an account service. */
    val DEMO = CardType("demo", "Demo", null, Icons.Default.Science, CardOrigin.Account(ProviderChoice.DEMO))

    /** Any card with a fixed QR code or barcode on it. */
    val OTHER = CardType("other", null, R.string.add_card_other, Icons.Default.QrCode2, CardOrigin.StaticCode)

    val ALL: List<CardType> = listOf(MULTISPORT, DEMO, OTHER)

    fun byId(id: String): CardType? = ALL.firstOrNull { it.id == id }

    /** The account type behind a provider. */
    fun account(provider: ProviderChoice): CardType = when (provider) {
        ProviderChoice.MULTISPORT -> MULTISPORT
        ProviderChoice.DEMO -> DEMO
    }

    /**
     * What Add a card offers, in order: the services by name, then Other.
     * One account at a time for now, so only the selected backend's type.
     */
    fun addable(provider: ProviderChoice): List<CardType> = listOf(account(provider), OTHER)
}
