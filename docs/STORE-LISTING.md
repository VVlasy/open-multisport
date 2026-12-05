# App Store listing — the prepared kit

Text fields live in `fastlane/metadata/en-US/` (the layout `fastlane deliver`
and Xcode's uploader both read); paste them into App Store Connect, or run
deliver. Character counts are within Apple's limits.

| Field | File | Limit | Used |
|-------|------|-------|------|
| Name | name.txt | 30 | 9 |
| Subtitle | subtitle.txt | 30 | 29 |
| Promotional text | promotional_text.txt | 170 | 130 |
| Keywords | keywords.txt | 100 | 71 |
| Description | description.txt | 4000 | ~1.1k |
| What's New | release_notes.txt | 4000 | short |
| Support URL | support_url.txt | — | Pages |
| Marketing URL | marketing_url.txt | — | Pages |
| Privacy URL | privacy_url.txt | — | Pages |

Promotional text and What's New can be changed without a new build; the rest
are tied to a version.

**1.3 is the rename.** The name, subtitle, keywords, descriptions and release
notes in every language say Fitnesska; the icon and the in-app marks are
drawn by `scripts/brand-icons.py`. The screenshots in App Store Connect and
Google Play still show the old name and the sign-in-first flow, so the whole
set has to be captured again with the recipe below - the wallet first, then
a card, alerts and settings - before 1.3 goes live. The bundle and package
ids did not change, so the listings, ratings and the installed base carry
over.

## Screenshots
Captured at exact App Store pixel sizes into `build/store/` (ignored by git):
- **iPhone 6.9"** (1320×2868): card, alerts, settings, one folder per language
  (`phone/<lang>/`). This size alone satisfies the iPhone requirement; App
  Store Connect scales it for smaller phones.
- **Apple Watch** (422×514, the Ultra 3 tier): the card face, per language
  (`watch/<lang>/card.png`). App Store Connect wants one watch size used
  consistently across every localization, so replace all of them together.
- **Cover** (`cover/<lang>.png` at 1320×2868 and `cover/<lang>-landscape.png`
  at 2868×1320, and the same pair under `cover/6.5/` at 1284×2778 and
  2778×1284): a white page with the app name and the tagline ("Check-in
  code everywhere you wanted it", localized in the script) top-left, one
  line, and the iPhone and Apple Watch, framed, bottom-right - drawn by
  `scripts/store-cover.py` from the two captures above. Drawn frames, no
  third-party device art. Goes first in the set; pick the orientation that
  matches the rest of the set, App Store Connect wants one per set.

  Which file goes where: App Store Connect has an **iPhone 6.9" Display**
  slot (1320×2868 / 2868×1320) and a **6.5" Display** slot (1284×2778 /
  2778×1284 or 1242×2688 / 2688×1242), and each rejects the other's pixels
  with a list of the sizes it wants. The 1.1 set went into the 6.9" slot,
  which is enough on its own; the `6.5/` files exist for the other slot.

### Recipe
The phone shots come from a UI-test "camera", not by hand, so they are
repeatable for every release. It forces the demo provider through launch
arguments and cannot touch a real account.

```bash
./scripts/gen-xcode.sh                          # once, after shared/ changes
P=<iPhone 17 Pro Max udid>; W=<Apple Watch Ultra 3 udid>   # a paired pair: xcrun simctl list pairs
xcrun simctl boot $P; xcrun simctl boot $W
xcrun simctl status_bar $P override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3

# the face: the demo card has no photo URL, so the picture on the card is the
# locally chosen avatar in the app's container - put the stock portrait there
# (a square JPEG; keep the .owner stamp beside it, it names the demo account)
C=$(xcrun simctl get_app_container $P app.openmultisport.ios data)
cp <square portrait>.jpg "$C/Documents/avatar_demo.jpg"

# phone: one launch per language, three screens each
TEST_RUNNER_OM_LANGS=en,cs,sk,bg,hr,tr TEST_RUNNER_OM_SHOT_DIR=$PWD/build/store/phone \
  xcodebuild test -project iosApp/OpenMultisport.xcodeproj -scheme OpenMultisportScreenshots \
  -destination "platform=iOS Simulator,id=$P" -only-testing:OpenMultisportUITests/StoreScreenshots/testPhoneScreens

# let the phone sync the card to the watch (English run), then capture the watch per language
xcodebuild test ... -only-testing:OpenMultisportUITests/StoreScreenshots/testSyncCardToWatch
for l in en cs sk bg hr tr; do
  xcrun simctl terminate $W app.openmultisport.ios.watchkitapp
  xcrun simctl launch $W app.openmultisport.ios.watchkitapp -AppleLanguages "($l)"; sleep 5
  xcrun simctl io $W screenshot build/store/watch/$l/card.png
done

# the cover, from the phone and watch captures (Pillow: pip3 install pillow)
python3 scripts/store-cover.py
```

The watch simulator ignores `status_bar` overrides, so its clock shows the real
time. These are clean simulator captures of the demo card ("Kristýna
Nováková"); nothing from a real account appears in them.

## The two URLs
`site/` is published to GitHub Pages by `.github/workflows/pages.yml`. Turn it on
once: repo **Settings → Pages → Source → GitHub Actions**. The pages then live at:
- Support:  https://vvlasy.github.io/open-multisport/support
- Privacy:  https://vvlasy.github.io/open-multisport/privacy
- Landing:  https://vvlasy.github.io/open-multisport/

Only `site/` is published — the internal `docs/` stay private to the repo.

## App Review notes (for the public store / external TestFlight only)
Internal TestFlight needs none of this. For anything that hits App Review:
- **Demo account.** Review must get past the login (Guideline 2.1). Put this
  in App Review Information → Sign-In Information, verbatim:
  - Email: `appreview@openmultisport.app`
  - Password: `Turnstile-9241`
  - Notes: *"Signing in with these credentials uses a built-in demo backend —
    no real membership account is touched. The setup flow asks for a phone
    number (any number works, no SMS is actually sent) and a verification
    code: enter `123456`. A submitted photo self-approves after one minute."*

  The demo deliberately does not display the code in review mode, so the
  reviewer needs it from these notes. Do NOT hand out real membership
  credentials.
- **Guideline 5.2.2.** A third-party client of someone else's service can be
  asked for that party's permission. See `docs/APPSTORE.md`; the honest paths
  are the generic/demo build or written permission from the provider.
- **Export compliance** is already answered in Info.plist
  (`ITSAppUsesNonExemptEncryption: false`, HTTPS only).
- **Privacy "nutrition label"** in App Store Connect: answer **Data Not
  Collected** — the app has no analytics and sends nothing to the developer.
  Credentials stored in Keychain and sent only to the provider is not
  "collection" by the developer.
