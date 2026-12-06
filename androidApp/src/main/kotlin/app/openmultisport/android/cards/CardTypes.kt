package app.openmultisport.android.cards

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DirectionsRun
import androidx.compose.material.icons.filled.FitnessCenter
import androidx.compose.material.icons.filled.QrCode2
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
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
    /** A placeholder for when the type has no icon of its own. */
    val icon: ImageVector,
    val origin: CardOrigin,
    /** The type's own icon, a square drawable, once it has one. */
    @DrawableRes val iconRes: Int? = null,
    /** A picture of the card bundled with the app, for a service that sends none. */
    @DrawableRes val artRes: Int? = null,
    /**
     * Whether the service keeps a photo of the member with the card. One that
     * does not gets no portrait on its page, rather than an empty one.
     */
    val hasMemberPhoto: Boolean = true,
    /**
     * Whether the service ties the card to one device, which then has to
     * claim it. One that does not has no registration to show in Settings.
     */
    val hasDeviceRegistration: Boolean = true,
) {
    val isAccount: Boolean get() = origin is CardOrigin.Account

    @Composable
    fun name(): String = brandName ?: stringResource(nameRes!!)
}

object CardTypes {
    val MULTISPORT = CardType(
        "multisport", "MultiSport", null, Icons.Default.DirectionsRun, CardOrigin.Account(ProviderChoice.MULTISPORT),
        iconRes = R.drawable.card_type_multisport,
    )


    val MAXFITNESS = CardType(
        "maxfitness", "Max Fitness", null, Icons.Default.FitnessCenter, CardOrigin.Account(ProviderChoice.MAXFITNESS),
        iconRes = R.drawable.card_type_maxfitness,
        artRes = R.drawable.card_art_maxfitness,
        hasMemberPhoto = false,
        hasDeviceRegistration = false,
    )

    /** Any card with a fixed QR code or barcode on it. */
    val OTHER = CardType("other", null, R.string.add_card_other, Icons.Default.QrCode2, CardOrigin.StaticCode)

    val ALL: List<CardType> = listOf(MULTISPORT, MAXFITNESS, OTHER)

    /** Every account service, in the order Add a card offers them. */
    val ACCOUNTS: List<CardType> get() = ProviderChoice.entries.map(::account)

    fun byId(id: String): CardType? = ALL.firstOrNull { it.id == id }

    /** The account type behind a provider. */
    fun account(provider: ProviderChoice): CardType = when (provider) {
        ProviderChoice.MULTISPORT -> MULTISPORT
        ProviderChoice.MAXFITNESS -> MAXFITNESS
    }

    /** What Add a card offers, in order: the services by name, then Other. */
    val ADDABLE: List<CardType> get() = ACCOUNTS + OTHER
}

/** A type's mark: its own icon, rounded like an app icon, or the stand-in on an accent tile. */
@Composable
fun CardTypeBadge(type: CardType, size: Dp) {
    val shape = RoundedCornerShape(size * 0.22f)
    if (type.iconRes != null) {
        Image(
            painter = painterResource(type.iconRes),
            contentDescription = null,
            modifier = Modifier.size(size).clip(shape),
        )
    } else {
        Box(
            Modifier.size(size).clip(shape).background(MaterialTheme.colorScheme.primary),
            contentAlignment = Alignment.Center,
        ) { Icon(type.icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(size * 0.6f)) }
    }
}
