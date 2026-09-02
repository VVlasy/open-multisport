# App Store listing — the prepared kit

Text fields live in `fastlane/metadata/en-US/` (the layout `fastlane deliver`
and Xcode's uploader both read); paste them into App Store Connect, or run
deliver. Character counts are within Apple's limits.

| Field | File | Limit | Used |
|-------|------|-------|------|
| Name | name.txt | 30 | 14 |
| Subtitle | subtitle.txt | 30 | 27 |
| Promotional text | promotional_text.txt | 170 | 130 |
| Keywords | keywords.txt | 100 | 71 |
| Description | description.txt | 4000 | ~1.1k |
| What's New | release_notes.txt | 4000 | short |
| Support URL | support_url.txt | — | Pages |
| Marketing URL | marketing_url.txt | — | Pages |
| Privacy URL | privacy_url.txt | — | Pages |

Promotional text and What's New can be changed without a new build; the rest
are tied to a version.

## Screenshots
Captured at exact App Store pixel sizes, in `<repo>/(build artifacts, not
committed)`:
- **iPhone 6.9"** (1320×2868): card, notifications, settings — this size alone
  satisfies the iPhone requirement; App Store Connect scales it for smaller
  phones.
- **Apple Watch** (422×514, newest tier): the card face.

These are clean simulator captures with a 9:41 status bar. They are honest
product shots, not marketed frames. If you submit publicly, framed-and-captioned
versions convert better — ask and I'll produce them as a design pass.

## The two URLs
`site/` is published to GitHub Pages by `.github/workflows/pages.yml`. Turn it on
once: repo **Settings → Pages → Source → GitHub Actions**. The pages then live at:
- Support:  https://vvlasy.github.io/open-multisport/support
- Privacy:  https://vvlasy.github.io/open-multisport/privacy
- Landing:  https://vvlasy.github.io/open-multisport/

Only `site/` is published — the internal `docs/` stay private to the repo.

## App Review notes (for the public store / external TestFlight only)
Internal TestFlight needs none of this. For anything that hits App Review:
- **Demo account.** Review must get past the login (Guideline 2.1). The app
  ships a **Demo** provider (Settings → Developer → Backend) that needs no real
  account and no SMS — point the reviewer at it in App Review notes, or set the
  build's default provider to demo for the reviewed binary. Do NOT hand out real
  membership credentials.
- **Guideline 5.2.2.** A third-party client of someone else's service can be
  asked for that party's permission. See `docs/APPSTORE.md`; the honest paths
  are the generic/demo build or written permission from the provider.
- **Export compliance** is already answered in Info.plist
  (`ITSAppUsesNonExemptEncryption: false`, HTTPS only).
- **Privacy "nutrition label"** in App Store Connect: answer **Data Not
  Collected** — the app has no analytics and sends nothing to the developer.
  Credentials stored in Keychain and sent only to the provider is not
  "collection" by the developer.
