package app.openmultisport.wear

import android.content.Context
import app.openmultisport.core.cards.LocalCard
import app.openmultisport.core.cards.LocalCards
import app.openmultisport.link.WearKeys
import com.google.android.gms.wearable.DataMap

/**
 * The wallet as the phone last sent it: the person's own cards, which card
 * opens first and the type of the account card. The twin of the Apple
 * watch's cached wallet. Ids are the phone's: an account card's type id
 * (`multisport`, `demo`), or a card's own id.
 */
data class WatchWallet(
    val cards: List<LocalCard> = emptyList(),
    val defaultCard: String? = null,
    val accountType: String = "multisport",
) {
    /** The account card's name, as the phone's card-type registry has it. */
    val accountName: String
        get() = ACCOUNT_NAMES[accountType] ?: ACCOUNT_NAMES.getValue("multisport")

    /** Which card opens first, from the wallet's ids in wallet order. */
    fun resolveDefault(entryIds: List<String>): String? =
        // "none": the phone chose no default, so the list shows first.
        if (defaultCard == "none") null else defaultCard?.takeIf { it in entryIds } ?: entryIds.firstOrNull()

    companion object {
        private val ACCOUNT_NAMES = mapOf("multisport" to "MultiSport", "demo" to "Demo")

        fun load(context: Context): WatchWallet =
            WearStore(context).readWallet()?.let(::from) ?: WatchWallet()

        fun from(map: DataMap): WatchWallet = WatchWallet(
            cards = map.getDataMapArrayList(WearKeys.WALLET_CARDS).orEmpty().mapNotNull { row ->
                // A symbology this build does not know is skipped rather than
                // drawn as something a reader would turn away.
                val symbology = LocalCards.symbologyNamed(row.getString(WearKeys.CARD_SYMBOLOGY) ?: "") ?: return@mapNotNull null
                LocalCard(
                    id = row.getString(WearKeys.CARD_ID) ?: return@mapNotNull null,
                    name = row.getString(WearKeys.CARD_NAME) ?: return@mapNotNull null,
                    payload = row.getString(WearKeys.CARD_PAYLOAD) ?: return@mapNotNull null,
                    symbology = symbology,
                    note = row.getString(WearKeys.CARD_NOTE) ?: "",
                    colorHex = row.getString(WearKeys.CARD_COLOR) ?: LocalCards.COLOURS.first(),
                    createdAtMillis = 0L,
                )
            },
            defaultCard = map.getString(WearKeys.WALLET_DEFAULT)?.takeIf { it.isNotEmpty() },
            accountType = map.getString(WearKeys.WALLET_ACCOUNT)?.takeIf { it.isNotEmpty() } ?: "multisport",
        )
    }
}
