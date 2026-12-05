package app.openmultisport.link

import app.openmultisport.core.sync.WatchSync

/**
 * The Android half of the phone-to-watch contract.
 *
 * `WatchSync` in the shared core holds everything both platforms carry: the
 * snapshot, custody and its stamp, the revoke reason.
 * What is here is what only the Wearable Data Layer needs - item paths, asset
 * keys, node addressing - the way `WatchRequest.swift` and `WatchAvatar.swift`
 * hold the WatchConnectivity-only half on Apple. Compiled into both Android
 * modules from this one file, so there is exactly one definition.
 */
object WearKeys {

    /** Phone → watch: the one retained card item. Latest value wins. */
    val CARD_PATH: String = WatchSync.DATA_PATH

    /**
     * Watch → phone: what this watch believes and that it is alive.
     *
     * One item per watch, suffixed with its id. It is the check-in, the
     * custody acknowledgement and the queued snapshot request in one: the
     * Data Layer delivers it whenever the two next meet, with no app open on
     * either side, which is what WatchConnectivity's `transferUserInfo` gave
     * the Apple pair.
     */
    const val WATCH_STATE_PATH_PREFIX: String = "/open-multisport/watch/"

    /** Watch → phone message: "send me a fresh snapshot now". Body: [requestBody]. */
    val REQUEST_PATH: String = WatchSync.DATA_PATH + "/request"

    /** Watch → phone message: "I am still here". Body: [requestBody]. */
    const val CHECKIN_PATH: String = "/open-multisport/checkin"

    /**
     * Stamped on every phone item. The Data Layer drops a byte-identical
     * item, and the watch would otherwise never learn the card was re-checked.
     */
    const val SYNCED_AT: String = "syncedAt"

    /** The phone's app language, adopted by the wrist. Last one wins, no stamp. */
    const val LANGUAGE: String = "appLanguage"

    /** The phone's chosen look ([AppTheme.code]), adopted by the wrist the same way. */
    const val THEME: String = "appTheme"

    /**
     * Phone → watch: the preferences alone - language and look - on a retained
     * item of their own. They ride on every card item too, but a card item is
     * only written when there is a card the wrist may show, and a person who
     * switches the look while the card is set up elsewhere should still see
     * the change. This item has no custody in it, so it is safe to write at
     * any moment.
     */
    const val PREFERENCES_PATH: String = "/open-multisport/preferences"

    /**
     * Phone → watch: the person's own cards, which card opens first and the
     * account card's type, on a retained item of their own - the watch lists
     * the whole wallet, not only the account card. Latest value wins: it is
     * always the whole wallet, so a card deleted on the phone goes from the
     * wrist with the next item. No custody in it; safe to write at any time.
     */
    const val WALLET_PATH: String = "/open-multisport/wallet"

    /** The cards, a `DataMap` list; each with the [CARD_ID]… fields below. */
    const val WALLET_CARDS: String = "walletCards"

    /** The default card's id - an account type id or a card's own id - or empty. */
    const val WALLET_DEFAULT: String = "walletDefault"

    /** The account card's type id (`multisport`, `demo`), so the wrist can name it. */
    const val WALLET_ACCOUNT: String = "walletAccount"

    const val CARD_ID: String = "id"
    const val CARD_NAME: String = "name"
    const val CARD_PAYLOAD: String = "payload"
    const val CARD_SYMBOLOGY: String = "symbology"
    const val CARD_NOTE: String = "note"
    const val CARD_COLOR: String = "color"

    /** Holder photo, as a Data Layer `Asset` (JPEG, see [WatchImages]). */
    const val AVATAR: String = "avatar"

    /** Card artwork, likewise. */
    const val CARD_ART: String = "cardArt"

    // ── The watch-state item ─────────────────────────────────────────
    const val DEVICE: String = "device"
    const val CHECKIN_AT: String = "checkInAt"
    const val WANTS_SNAPSHOT: String = "wantsSnapshot"
    const val REQUESTED_AT: String = "requestedAt"

    // ── Capabilities, from res/values/wear.xml on each side ──────────
    const val PHONE_CAPABILITY: String = "open_multisport_phone"
    const val WEAR_CAPABILITY: String = "open_multisport_wear"

    /** The message body both request paths carry: the sender's device id. */
    fun requestBody(deviceId: String): ByteArray = deviceId.toByteArray(Charsets.UTF_8)
}
