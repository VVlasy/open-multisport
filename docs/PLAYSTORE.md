# Google Play

The Android counterpart of [APPSTORE.md](APPSTORE.md). The same caution applies:
Play's *Unauthorized Use of a Third-Party Service* and impersonation policies
are the Android-side reading of App Review 5.2.2, and the listing must not use
the MultiSport name or artwork. Everything below assumes an internal-testing
release first; nothing here needs a public listing to work.

## What is already wired

| Piece | Where |
|-------|-------|
| Release signing with an upload key, from env vars | `androidApp/build.gradle.kts`, `wearApp/build.gradle.kts` |
| Version codes that never collide (phone `N`, watch `1000000 + N`) | same, from `OM_BUILD_NUMBER` |
| Upload workflow: bundles, mappings, `internal` + `wear:internal` tracks | `.github/workflows/play.yml` |
| One-time secrets setup (creates the upload keystore if needed) | `scripts/set-play-secrets.sh` |
| Same build on this machine, for when CI minutes are out | `scripts/play-bundles.sh` |
| Does the service account reach the app yet? Says what is missing | `scripts/play-access-check.py` |
| Store listing texts and images, per language, through the API | `scripts/play-listing.py` |
| Promote the tested internal build to production, both form factors | `scripts/play-promote.py` |
| Phone and Wear OS screenshots from the emulators | `scripts/android-screenshots.sh` |

The workflow gates on the secrets and skips cleanly until they exist, exactly
as the TestFlight one does. Play refuses debug-signed bundles, so a local build
without `OM_SIGNING_DIR` cannot be uploaded by accident.

## Checklist

### Account and app
- [x] Google Play developer account (September 2026). **Personal accounts
      created after 13 Nov 2023 must run a closed test with 12 testers for 14
      continuous days before production access** - start that clock early:
      the closed track can open the day the first bundle is up.
- [ ] Create the app: package `app.openmultisport.android`, free, app (not game).
- [ ] Play App Signing accepted (the default). Our key is only the *upload* key;
      Play holds the signing key and can reset a lost upload key.
- [x] Service account: Google Cloud → IAM → create, JSON key
      (`openmultisport-github@openmultisport.iam.gserviceaccount.com`, saved
      as `$OM_SIGNING_DIR/play/service-account.json`).
- [x] `scripts/set-play-secrets.sh` run (2026-09-30): upload keystore
      generated, five repo secrets set. The upload certificate's SHA-256, for
      App integrity if Play ever asks:
      `BC:E6:0B:DA:96:FD:C4:6F:7B:D0:3F:AF:82:39:9D:04:23:04:69:F5:B2:55:06:9B:25:26:79:EC:3F:5C:96:62`.
- [ ] **Enable the Google Play Android Developer API** in the Cloud project
      that owns the service account (APIs & Services → Library →
      "Google Play Android Developer API" → Enable). Without it every call
      is a 403 no matter what Play Console says.
- [ ] Play Console → Users and permissions → invite the service account's
      email with *Release to testing tracks* and *Manage production
      releases* on this app. Then `OM_SIGNING_DIR=~/.om-signing python3
      scripts/play-access-check.py` should say the app is reachable.
- [ ] Advanced settings → Form factors → **Add form factor → Wear OS**. The
      watch bundle uploads to the `wear:internal` track only after this.

### Store listing (both form factors)
- [x] Title, short (80) and full (4000) description, in six languages, in
      `fastlane/metadata/android/<locale>/` - the App Store texts reworded
      for Wear OS, the keystore and the Tile and complication. Play locales
      are `en-US`, `cs-CZ`, `sk`, `bg`, `hr`, `tr-TR`. Release notes per
      locale live in `fastlane/metadata/android/whatsnew/`, which the Play
      workflow attaches to every release it uploads.
- [x] `OM_SIGNING_DIR=~/.om-signing python3 scripts/play-listing.py --dry-run`,
      then without the flag: it writes the texts and replaces the icon, the
      feature graphic and the phone and watch screenshots for every locale
      from the captures under `build/store/` (done 2026-09-30). The service
      account needs *Manage store presence* for this, on top of the release
      permissions. Run it while no Play workflow is uploading: a commit on
      any edit - the workflow's bundle upload included - discards every other
      open edit, and the script then starts over from a fresh one, up to
      three times; the odd 503 from Play is retried on its own.
- [ ] App content (Policy → App content): privacy policy URL, ads (none),
      app access - give the review sign-in from `docs/STORE-LISTING.md`
      (email, password, SMS code `123456`), content rating questionnaire
      (utility, no user content), target audience (18+, or 13+ with no
      children's content), data safety (see below), news app (no),
      government app (no), financial features (none), health (none).
- [ ] App icon 512×512: `python3 scripts/store-cover.py` writes
      `build/store/play/icon-512.png` from the same artwork as the launcher.
- [x] Phone screenshots (min 2, 16:9 to 9:16, 320-3840 px), 1080×2400 from
      the emulator: `scripts/android-emulators.sh phone`, then once by hand
      on the emulator: sign in with the App Review credentials from
      `docs/STORE-LISTING.md` (they switch the app to the demo backend),
      and set the card up on the phone - any number, SMS code `123456`, and
      the stock portrait from the photo library (push it to
      `/sdcard/Pictures/` first). Generate mode, not copy mode, and
      developer mode off, or Settings shows wrench-marked rows. Then
      `scripts/android-screenshots.sh` captures card, alerts and settings in
      all six languages into `build/store/android/<lang>/` with a demo status
      bar. The 1.2 set is on the desktop under `OpenMultisport-AppStore/1.2/android`.
- [x] Wear OS screenshots (min 1, 384×384 or larger, square): the same
      `scripts/android-screenshots.sh` run captures `om_wear` too, into
      `build/store/wear/<lang>/{card,face}.png`, when the watch is up. The
      pairing made once in Android Studio survives reboots, but its data
      plane does not: after booting both, `adb -s emulator-5554 forward
      tcp:5601 tcp:5601` (the emulator script does this) and the Wearable
      service reports "1 connected" within half a minute. Keep the card on
      the phone for the capture - a watch that holds the card gets no
      snapshot pushes and stays in whatever language it last heard. The
      listing must mention the watch, the Tile and the complication; the
      Wear OS review checks for it.
- [x] Feature graphic 1024×500: `scripts/store-cover.py` writes
      `build/store/play/feature-<lang>.png` from the Android and Wear
      captures - the phone alone while there is no watch capture. It never
      draws one from the Apple captures.
- [ ] Privacy policy URL: https://vvlasy.github.io/open-multisport/privacy
- [ ] Data safety form: account credentials and a photo are collected, sent
      only to the provider's own API, encrypted in transit, deletable by
      signing out. No third-party SDKs collect anything. Location (1.3 on) is
      read on the device only, for the map's own-position dot: not collected
      or shared in the form's sense. The permissions declaration needs
      location (map) and notifications named.
- [ ] Content rating questionnaire (IARC) - utility, no user content.
- [ ] Target API: 36 already, above the 2026 floor for both form factors.

### First upload
- [ ] The first release of a never-published app can only be a **draft**
      when it comes through the API. So the first upload is a manual run of
      the workflow, not a push: Actions → Google Play → Run workflow, the
      branch of choice, status `draft` (or `gh workflow run play.yml --ref
      <branch> -f track=internal -f status=draft`). It builds both bundles
      signed with the upload key and leaves a draft release on `internal`
      and on `wear:internal`.
- [ ] Roll the two drafts out in Play Console: Testing → Internal testing →
      the release → Review → Start rollout, and the same under the Wear OS
      form factor. Add the tester list (Gmail addresses or a Google Group).
      From then on the API accepts `completed`, and every push to `main`
      that touches the Android apps uploads a live internal release.
- [ ] By hand instead, if CI minutes are out: `OM_SIGNING_DIR=~/.om-signing
      OM_BUILD_NUMBER=<higher than the last upload> ./scripts/play-bundles.sh`
      and upload the two bundles in the console. Without the keystore they
      come out debug-signed, which Play rejects.
- [ ] Opt in to the Wear OS review (Advanced settings → Form factors).

### Production
- [ ] Production → Countries / regions: choose them in the console; the API
      can only read this, and `play-promote.py` refuses a track with none.
      The Wear OS production track is synced with the phone's by default.
- [ ] `OM_SIGNING_DIR=~/.om-signing python3 scripts/play-promote.py` shows
      the plan; `--go` writes the version codes on `internal` and
      `wear:internal` to `production` and `wear:production`, exactly the
      tested build, with the release notes; `--rollout 0.2` stages it.
      The very first production release can only be created as a **draft**
      through the API (Play: "Only releases with status draft may be
      created on draft app") - the script falls back to that by itself, and
      the console finishes it: Production → the draft → Review release →
      Start rollout, and the same under the Wear OS form factor (done for
      1.2 on 2026-09-30, version codes 113 and 1000113). Later releases go
      straight to completed. A business account needs no closed test first;
      a personal one owes the 14-day one. The first production release then
      sits in Google's review for some days before it is live.

### Every later release
- [ ] Bump `versionName` in both `build.gradle.kts` files when it matters.
- [ ] Version codes come from the run number; if uploading by hand, pass a
      higher `OM_BUILD_NUMBER` than the last upload.
- [ ] `fastlane/metadata/<locale>/release_notes.txt` doubles as the
      "What's new" text; paste it into the release.

## Wear OS specifics

- The watch app declares `android.hardware.type.watch` as required and is
  standalone-capable, which is what routes it to watches and keeps it off
  phones. Do not set `required="false"` on that feature.
- Play delivers the Wear track's bundle to watches and the phone track's bundle
  to phones; users install the watch app from the watch's Play Store or from
  the phone listing's "install on more devices".
