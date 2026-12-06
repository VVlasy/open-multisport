package app.openmultisport.android.cards

import android.content.Context

/**
 * Which card opens first: in the app on launch, and on the watch.
 *
 * Chosen in Settings, as a wallet entry's id - an account card's type id (see
 * [CardTypes]) or a static card's own id, the same ids the iPhone app stores.
 * The watch is sent the choice with the wallet. Unset, or pointing at a card
 * that has since gone, it falls back to the first card in the wallet.
 */
object DefaultCard {
    private const val PREFS = "wallet"
    private const val KEY = "defaultCard"

    fun stored(context: Context): String? =
        prefs(context).getString(KEY, null)?.takeIf { it.isNotEmpty() }

    fun set(context: Context, id: String?) {
        prefs(context).edit().putString(KEY, id ?: "").apply()
    }

    /** The stored value for "open no card by itself": the app starts on the wallet, the watch on its list. */
    const val NONE = "none"

    /** @param entryIds the wallet's entries, in wallet order. */
    fun resolve(stored: String?, entryIds: List<String>): String? =
        if (stored == NONE) null else stored?.takeIf { it in entryIds } ?: entryIds.firstOrNull()

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
