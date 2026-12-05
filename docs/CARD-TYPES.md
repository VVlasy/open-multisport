# Card types

The wallet holds cards of several **types**. Each type is one entry in a
registry, and the screens that list or add cards ask the registry instead of
knowing about MultiSport by name:

| | iPhone + Apple Watch | Android |
|---|---|---|
| Registry | `iosApp/Shared/CardTypes.swift` (`CardTypes`) | `androidApp/.../cards/CardTypes.kt` |
| Wallet entries | `CardModel.walletEntries` | `WalletScreen` (tiles from the registry) |
| Add a card | `AddCardChooser` lists `CardTypes.addable` | `AddCardChooser(types = CardTypes.addable(...))` |
| Default card | `DefaultCard` (ids from `walletEntries`) | `cards/DefaultCard.kt`, Settings → Cards |
| Watch list | `WatchWalletScreen` (account type id sent by the phone) | Wear OS `WatchWalletScreen`, fed by `WearLink.sendWallet` |

Both registries use the same ids. The ids are stored (the default card) and
sent to the watch, so an id never changes once it has shipped.

## The two kinds of type

- **Account** (`CardOrigin.account(provider)`): you sign in to a service, and
  its card comes from the service's server with a live code, a photo and a
  plan. The watch mirrors it. The backend is a `SportsProvider` in the shared
  Kotlin core. Today: `multisport`, plus `demo` for development.
- **Static code** (`CardOrigin.staticCode`): a QR code or barcode printed on a
  card, read off a photo or typed in, and stored on the device as a
  `LocalCard`. Today: `other`.

## Adding a service

1. Write its `SportsProvider` in `shared/` (sign-in, card snapshot, check-in
   credential), the same way `MultisportProvider` is written.
2. Add a `ProviderChoice` case on both platforms and a `CardType` with a new,
   stable id in both registries. Give it an icon asset (`iconAsset` on iOS)
   when there is one (`iconRes` on Android; MultiSport's is
   `CardTypeMultisport` / `card_type_multisport`). Until then the SF Symbol or
   Material icon stands in.
3. Add a "not affiliated" line for the new name. Add a card already shows one
   for every account type.

Storage is per provider: `ProviderStorage` (shared) keeps each account's keys
under `<type id>/`, and moves the single-account layout of 1.2 there once, on
first launch. What is still single-account: the app runs one `SportsProvider`
client at a time.
