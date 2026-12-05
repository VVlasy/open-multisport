# The Garmin watch app

The card on a Garmin wrist, over Garmin Connect Mobile. Same rules as the
Apple and Wear OS apps - every watch mirrors the phone: after sign-in the
phone sends the card to every watch, all of them show the code at once, and
a revoke or a sign-out takes it away again. Built around the one thing that
is different: a Garmin reaches the phone only through Garmin Connect Mobile,
over a link that is slower and less reliable than WatchConnectivity or the
Data Layer, and it never reaches the server itself. Design in [docs/GARMIN.md](../docs/GARMIN.md);
the store checklist in [docs/GARMIN-STORE.md](../docs/GARMIN-STORE.md).

```
source/
  OpenMultisportApp.mc   app entry; opens the phone link, checks in
  PhoneLink.mc           messages to and from the phone, acknowledgements
  Custody.mc             storage, custody stamps, what the phone last sent
  VisitCode.mc           MultiSport's visit code, from the id and the clock
  QrCode.mc              a QR encoder, ported from the Swift one
  Avatar.mc              the member's photo: raw pixels in, painted a few rows a tick
  CardView.mc            two pages: the code (or why not), and the scrolling card
  CardDelegate.mc        tap/select/sideways swipe turn the page; drag, flick and
                         up/down scroll the card; menu asks the phone afresh
manifest.xml             products, permissions (Communications only), languages
monkey.jungle            build description
resources/               strings, launcher icon; resources-ces/ Czech
build.ps1 / build.sh     build, sideload over USB, simulate, package
```

## One-time setup

Nothing in the toolchain installs itself, and none of it is on this
repository's CI. Three steps, once per machine:

1. **Connect IQ SDK Manager.** Download it from
   <https://developer.garmin.com/connect-iq/sdk/> (a Garmin account is
   needed), run it, sign in, and install the newest SDK plus the device files
   for your watch. It puts SDKs under `%APPDATA%\Garmin\ConnectIQ\Sdks`
   (Windows) or `~/Library/Application Support/Garmin/ConnectIQ/Sdks` (macOS)
   and the build scripts find the current one from `current-sdk.cfg`.

   The compiler needs a definition per product (`Devices/<product>/
   compiler.json` and friends) for every id in `manifest.xml`; the
   simulator needs the firmware images and fonts next to them. The SDK
   Manager installs both. Without its GUI - a build box, or a shell -
   `connect-iq-sdk-manager` (<https://github.com/lindell/connect-iq-sdk-manager-cli>,
   `brew install lindell/connect-iq-sdk-manager-cli/connect-iq-sdk-manager-cli`)
   does the same from a terminal: `login`, then `sdk set '^9.2'` and
   `device download --manifest manifest.xml` (add `-F` for the simulator
   fonts). The SDK itself is a public download, listed at
   <https://developer.garmin.com/downloads/connect-iq/sdks/sdks.json>;
   the device files are what the Garmin sign-in is for.
2. **A developer key.** Every build is signed with it, and the store ties an
   app to the key it was first uploaded with - keep it, and keep it out of
   the repo (`.gitignore` already excludes `developer_key*`):
   ```bash
   mkdir -p ~/.garmin/connectiq
   openssl genrsa -out /tmp/ciq.pem 4096
   openssl pkcs8 -topk8 -inform PEM -outform DER -in /tmp/ciq.pem -out ~/.garmin/connectiq/developer_key -nocrypt
   rm /tmp/ciq.pem
   ```
   The scripts look there, or at `CIQ_DEVELOPER_KEY`.
3. **A Java runtime** (JDK 11 or newer) on `PATH`; `monkeyc` is a Java
   program. The Windows script also looks in the usual Android JDK folders.

The VS Code extension *Monkey C* (Garmin's) gives you a simulator launcher,
completion and inline errors on top of this; it uses the same SDK Manager
install.

## Building and running

```powershell
.\build.ps1                       # debug build for fenix7 -> bin\
.\build.ps1 -Device fr965 -Release
.\build.ps1 -Simulate             # the simulator, with the phone side faked by the SDK
.\build.ps1 -Sideload             # watch plugged in over USB (see below)
.\build.ps1 -Package              # the store upload (.iq), all products
.\build.ps1 -Strict               # the compiler's strict type check
.\build.ps1 -Test                 # the unit tests under test\, in the simulator
```

`build.sh` takes the same flags spelled `-d`, `-r`, `--simulate`,
`--sideload`, `--package`, `--strict`, `--test`.

Run the strict build before committing. The default build type-checks
gradually, and a Monkey C cast is a promise the compiler takes at its word:
`toUtf8Array() as ByteArray` compiled cleanly and would have thrown on the
wrist, because the method returns an Array of Numbers and `Hash.update`
wants a ByteArray. `-l 3` is what caught it.

The `.prg` goes to `GARMIN/Apps/` on the watch; unplug, and the app appears
under the watch's apps or activities list. How the folder is reached
depends on the watch. Older ones mount as a drive with a `GARMIN` folder,
which both scripts handle. Current ones - fenix 7, epix 2, the Forerunners
in the manifest - are MTP devices: macOS does not mount those, so
`build.sh --sideload` sends the file with libmtp (`brew install libmtp`),
finding `GARMIN/Apps` by its folder id and replacing a copy already there;
on Windows the watch appears under This PC as a portable device, and the
`.prg` is dropped into `GARMIN\Apps` in Explorer (`build.ps1 -Sideload`
handles only the drive-letter case). Sideloaded builds run only on watches
whose device files you installed, and show a "developer" tag in Garmin
Connect.

To talk to the phone a sideloaded watch app needs Garmin Connect Mobile
running on the phone, and on an iPhone the watch picked once in the phone
app (Settings → Garmin → Choose Garmin watches in Garmin Connect). Android
finds it by itself. The simulator can only fake the phone
side; the real round trip needs the real watch.

## Unit tests

`test/` holds `(:test)` functions the compiler only includes with `-t`;
`build.sh --test` builds them, starts the simulator if it is not up, and
runs them with `monkeydo -t`. They pin the port to the other platforms:
`VisitCodeTest` checks the visit code against the vectors the Kotlin core's
test holds, `QrCodeTest` checks the QR encoder against digests computed by
the Swift encoder it was ported from (size, dark-module count and a
polynomial digest of the grid, per payload and level), and `CustodyTest`
drives the mirror with the dictionaries `GarminSync` builds - the sync, the
stamp guard, the revoke, the sign-out, the photo hold, and the keys the
single-device betas left behind. The simulator prints "Communications transmit queue
full" between tests: that is the launch's check-in with no phone to take
it, not a failure.

## Testing without a MultiSport account

The phone app's Demo backend drives this watch exactly as it drives the
others: sign in with any email on the phone with the backend set to Demo,
set the card up with the fixed code, and open the app on the watch. The
visit code the watch draws is a real one for the demo's installation id.
