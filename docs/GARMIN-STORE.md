# Releasing the Garmin watch app on the Connect IQ Store

The checklist for `garminApp/`, from a first upload to an update. Read with
[APPSTORE.md](APPSTORE.md): the trademark constraint there applies to the
Connect IQ Store just as it does to the App Store and Play, and the Connect IQ
review is lighter than Apple's but it is a review.

## 0. Before any of this

- [ ] The watch app builds and runs on a real watch, sideloaded, and the whole
      mirror has been run against it with the phone app (sign in on the
      phone and the code appears on the watch; the same code on the phone,
      the watch and any other watch at once; offline with the phone away;
      the card activated on another device revokes it; sign-out clears it,
      also for a watch whose app was closed at the time). The simulator
      cannot stand in for the phone link.
- [ ] `garminApp/manifest.xml` lists only products that were actually tested
      or whose display is a size you have seen the code scan from. A product
      you have never run the app on is a product that will get a one-star
      review when the QR does not fit.
- [x] The launcher icon is the real mark: `resources/drawables/launcher_icon.png`
      is the Android app's 240x240 `logo_mark.png`, and the SDK scales it down
      to each product's launcher size (54 to 70 px) at build time. The build
      warns about the size difference once per product; that is the scaling,
      not a problem.

## 1. Developer account

- [ ] A Garmin account, the same one the SDK Manager signs in with.
- [ ] Register as a developer at <https://apps.garmin.com/developer/> (free;
      asks for a developer name, which is shown on the listing, and agreement
      to the Connect IQ developer terms).
- [ ] The **developer key** used to sign the first upload is the one the app
      is bound to for ever. Keep `~/.garmin/connectiq/developer_key` backed up
      somewhere that is not this repository. A lost key means a new app id
      and a new listing.

## 2. The manifest

- [ ] `id` - the 32-hex app id. Generated once (`garminApp/manifest.xml` has
      one), never changed after the first upload. `GarminSync.APP_ID` in the
      shared core must be the same string; the phone apps address the watch
      app by it.
- [ ] `type="watch-app"` - a full-screen app launched from the apps list, which
      is what a turnstile needs. Not a widget (no Communications in the
      background on older firmware) and not a data field.
- [ ] `minApiLevel="3.3.0"` - the floor for `Cryptography.Hash` (3.0.0), the
      `Storage` API the custody record uses (2.4.0) and the drag events the
      card page scrolls on (3.3.0). Raising it drops older watches from the
      product list; lowering it breaks the scroll or the fingerprint check.
- [ ] `permissions` - `Communications` only. Every permission is shown to the
      user at install; the fewer the better, and this app genuinely needs one.
- [ ] `languages` - `eng` and `ces` ship; adding a language means a
      `resources-<lang>/strings/strings.xml` and the tag.
- [ ] Version: the store takes the version from the upload dialog, not the
      manifest. Keep a `CHANGELOG` line per upload so the "what's new" text
      has a source.

## 3. Build the upload

```powershell
cd garminApp
.\build.ps1 -Package     # -> bin\OpenMultisport.iq, release, every product
```

- [ ] The `.iq` is built with `-r` (release) and `-e` (export) - the script
      does both - and signed with the developer key above.
- [ ] Open the `.iq` in the simulator once per product family before upload
      (`monkeydo` cannot run an `.iq`; build a `.prg` for one device of each
      family and check the code fills the screen and the sentences fit).

## 4. Store assets

The listing form at <https://apps.garmin.com/developer/> → **Upload an App**
asks for, in order:

- [ ] **App name**: "Fitnesska". Not "MultiSport" - see the trademark
      section of [APPSTORE.md](APPSTORE.md).
- [ ] **Description** (English, up to 4000 characters) - what it does, that
      it needs the phone app, and that sign-out on the phone clears it. Czech
      optional; the form takes one description per language the app lists.
- [ ] **What's new** - one line per upload.
- [ ] **Category**: Utilities (no better fit; it is not an activity app).
- [ ] **Icon**: 1024x1024 PNG, square, no transparency, no rounded corners
      (the store rounds it).
- [ ] **Hero image**: 1800x1000 PNG or JPEG, optional but the listing looks
      unfinished without one.
- [ ] **Screenshots**: at least one per supported *shape* (round 260, round
      280, round 416, round 454 cover the product list above), PNG at the
      display's native resolution, no device bezel. The simulator's
      File → Save Screenshot produces exactly these.
- [ ] **Support URL** and **privacy policy URL** - support on the GitHub
      Pages site (`site/support.md`); the privacy policy at
      <https://vvlasy.cz/en/fitnesska/privacy> (Czech at
      `/fitnesska/privacy`), the same text as `site/privacy.md`. The
      developer agreement requires a policy, says its URL may not move
      without a redirect, and wants it to say that data goes to the
      developer, not to Garmin. The watch stores the card number, plan,
      holder name, photo and the installation id; it sends nothing except
      to the phone.
- [ ] **Companion app links**: the App Store and Play listings of the phone
      app. The store shows them on the listing and GCM deep-links to them.
- [ ] **Source code link**: optional; the repository is public, so link it.

## 5. Upload and review

- [ ] Upload the `.iq`, fill the form, submit. Review typically takes a few
      working days; the usual rejections are a missing privacy policy, a
      permission the description does not explain, and screenshots with
      bezels.
- [ ] Once approved the app is live for every product in the manifest at
      once. There is no staged rollout and no beta channel on the Connect IQ
      Store; the **beta** mechanism is sideloading, and the **developer
      tag** on sideloaded builds is what keeps testers' installs apart from
      store ones.
- [ ] After approval, install from the store on the real watch and run the
      sign-in and the sign-out once more: the store build is signed and packaged differently
      from a sideload, and a store build that cannot talk to the phone app is
      the one failure mode nothing before this step catches.

## 6. Updates

- [ ] Same app id, same developer key, a higher version in the upload
      dialog. The product list can grow; shrinking it removes the app from
      those watches on their next sync.
- [ ] A protocol change on the phone side (`GarminSync.PROTOCOL_VERSION`)
      needs the watch app shipped first: the watch refuses a newer protocol
      and keeps its last card, so the order is watch, then phones.
- [ ] Garmin Connect Mobile updates the watch app automatically on the next
      sync once the store has it; there is nothing to push.

## What this checklist does not cover

- **Apple Watch and Wear OS** - [APPSTORE.md](APPSTORE.md) and
  [PLAYSTORE.md](PLAYSTORE.md).
- **The companion SDK on the phone** - the Connect IQ companion app SDK
  needs no store step of its own. On iOS the app declares the `gcm-ciq`
  URL scheme query and its own scheme for GCM to call back; on Android it
  queries the Garmin Connect Mobile package. Both are in the phone projects
  already.
