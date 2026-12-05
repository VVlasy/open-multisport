# open-multisport

**Fitnesska**: a wallet for gym cards, built around the thing the cards' own
apps do not have: **your check-in code on your watch**.

Any card goes in as a QR code or barcode, from a photo or by hand. A provider
that issues a live, rotating code - MultiSport is the one implemented - goes in
by signing in with the member's own account, and that card can be handed to
the watch. The app is not affiliated with any provider; MultiSport is a
trademark of its owner, and the only places the name appears are the store
description and the "not affiliated" notes. The product name lives in
`brand.properties` at the root and nowhere else, so it can change again.

The MultiSport provider shows how to connect to the MultiSport API and how to
generate the check-in QR codes its official app shows. The relevant files:

| What | Where |
|------|-------|
| API client — sign-in, card details, consents, notifications | [`MultisportProvider.kt`](shared/src/commonMain/kotlin/app/openmultisport/core/provider/multisport/MultisportProvider.kt) |
| Endpoint paths and regions | [`MultisportEndpoints.kt`](shared/src/commonMain/kotlin/app/openmultisport/core/provider/multisport/MultisportEndpoints.kt) |
| Request and response shapes | [`MultisportDtos.kt`](shared/src/commonMain/kotlin/app/openmultisport/core/provider/multisport/MultisportDtos.kt) |
| What the API actually does, as observed | [docs/API-NOTES.md](docs/API-NOTES.md) |
| QR code payload — the on-device visit-code generator | [`VisitCode.kt`](shared/src/commonMain/kotlin/app/openmultisport/core/code/VisitCode.kt) |
| Resolving a credential against the clock, once a second | [`CheckInCodeEngine.kt`](shared/src/commonMain/kotlin/app/openmultisport/core/code/CheckInCodeEngine.kt) |
| Drawing the QR — Android / Wear OS, iPhone / Apple Watch | [`BarcodeRenderer.kt`](shared/src/androidMain/kotlin/app/openmultisport/core/render/BarcodeRenderer.kt), [`CodeRenderer.swift`](iosApp/Shared/CodeRenderer.swift) |

One shared Kotlin core, four native apps — iPhone, Apple Watch, Android, Wear OS.
The watch renders the code from a locally cached snapshot and advances it from
the clock, so it works with the phone in a locker and no signal in the building.

> **Status.** All four apps are built: the iPhone and Apple Watch apps against
> the live MultiSport API, and — as of September 2026 — the Android and Wear OS
> apps at feature parity with them: the same card screen, setup wizard, photo
> change, notifications, settings, six languages, and the same phone-to-wrist
> sync (every watch mirrors the phone's code), plus a Wear OS Tile and a
> watch-face complication.
> The Demo backend runs the whole thing with no account. See
> [docs/ROADMAP.md](docs/ROADMAP.md) and [docs/DEVICE-FLOWS.md](docs/DEVICE-FLOWS.md).

---

## Quick start

### See it running now (no backend needed)

```bash
# Android + Wear OS  (needs an Android SDK; the build downloads platform 36 itself)
./gradlew :androidApp:installDebug :wearApp:installDebug
# ...or on emulators: scripts/android-emulators.sh creates and boots a phone
# and a Wear OS AVD and installs both apps. Pairing the two is Android
# Studio's job (Device Manager > Pair Wearable); the script says how.

# the shared core's test suite runs anywhere with a JDK
./gradlew :shared:jvmTest
```

### iPhone and Apple Watch (on a Mac)

```bash
./scripts/bootstrap-macos.sh     # checks Xcode, watchOS SDK, installs XcodeGen
./scripts/gen-xcode.sh           # builds the shared framework, generates the project
open iosApp/OpenMultisport.xcodeproj
```

Run the `OpenMultisport` scheme on an iPhone simulator, then `OpenMultisportWatch`
on a watch simulator. The demo provider gives you a rotating code that ticks down
on both, and the phone pushes its snapshot to the watch — the whole mechanism
works before any real API is involved.

### Map the real API

```bash
./tools/sniff/setup.sh                 # mitmproxy in a local venv
./tools/sniff/capture.sh --discover    # which hosts does the app talk to?
./tools/sniff/capture.sh               # record flows, secrets redacted
python3 tools/sniff/analyze.py         # -> api/observed/{inventory.md,openapi.json,endpoints.kt.txt}
```

Then fill in `MultisportEndpoints` and work through the `TODO(sniff)` markers in
`MultisportProvider`. Full walkthrough: **[docs/SNIFFING.md](docs/SNIFFING.md)**.

---

## How it fits together

```
shared/  (Kotlin Multiplatform)          models · providers · code engine
   │                                     HTTP · secure storage · watch payload
   ├── Shared.xcframework ──▶ iPhone (SwiftUI) ──WatchConnectivity──▶ Apple Watch (SwiftUI)
   └── :shared (AAR)      ──▶ Android (Compose) ──── Data Layer ────▶ Wear OS (Wear Compose)
```

Everything that is not a pixel lives in `shared/`. The four UIs are native —
which is not a preference but a requirement: watchOS cannot be targeted by
Flutter or React Native at all, so the watch app is SwiftUI in every possible
design. The only real question was whether the logic behind it is written once
or four times.

Two types carry the design:

- **`SportsProvider`** — the seam between the app and a backend. Screens are
  written against it, never against MultiSport. `DemoProvider` works today;
  `MultisportProvider` is real code waiting on endpoint paths.
- **`CardSnapshot`** — everything the card screen needs, in one serializable
  value. It is the cache, the UI state *and* the watch payload, which is exactly
  what lets the watch render with no network.

More in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### Why the watch can work alone

`CheckInCredential` comes in three shapes, and which one the real API uses
decides how good the watch can be:

| Shape | On the watch |
|-------|--------------|
| `Static` | always works — the code never changes |
| `Rotating` | always works — derived from a seed and the clock, offline, forever |
| `Issued` | limited — the server mints it with an expiry, so a stale watch needs the phone |

For the rotating case the core derives codes with HMAC-SHA1/SHA-256 written in
common Kotlin (Kotlin/Native ships no crypto), verified against the RFC 4226 and
6238 test vectors. Establishing which shape MultiSport uses is capture step 5 —
open the card screen in Airplane Mode and see whether it still renders.

Details, and the phone↔watch protocol: [docs/WATCH.md](docs/WATCH.md).

---

## Repository layout

| Path | What is in it |
|------|---------------|
| `shared/` | the Kotlin Multiplatform core and its tests |
| `iosApp/` | XcodeGen spec and SwiftUI for iPhone and Apple Watch |
| `androidApp/` | Compose phone app |
| `wearApp/` | Wear OS app, Tile and complication |
| `androidCommon/` | the Android-only half of the phone↔watch contract, compiled into both Android modules |
| `tools/sniff/` | mitmproxy addon, capture / analyse / replay scripts |
| `api/observed/` | generated endpoint inventory and OpenAPI draft (after a capture) |
| `docs/` | architecture, sniffing, watch design, API notes, App Store, roadmap |
| `scripts/` | macOS bootstrap, Xcode generation, Android emulators, `android-strings.py`, `verify.sh` |

`./scripts/verify.sh` runs everything checkable on the current machine and skips
what is not installed.

---

## Building the API client honestly

The MultiSport API is undocumented, so the client is reconstructed from traffic
captured on **your own device, using your own account, for data that is already
yours**. The tooling is built to keep that clean:

- captures are **redacted by default** — a secret becomes a descriptor with its
  length, character shape and a short hash, so you can tell that two tokens
  match, or that a code is "6 digits", without the value touching disk
- real values go to a gitignored sidecar that only `replay.py` reads
- `captures/` is gitignored outright

Don't automate against the API faster than a person would, don't probe endpoints
outside normal app use, and don't publish captures. If the app turns out to pin
its certificate, [docs/SNIFFING.md §7](docs/SNIFFING.md) covers what you can
still learn without defeating that.

## Distribution

Running this on your own devices is straightforward. Putting a third-party
client for someone else's service on the App Store is not — App Review guideline
5.2.2 wants the service operator's permission, and the MultiSport name and logo
are Benefit Systems' trademarks. That is why the shipped app is a generic card
wallet under its own name, with the provider as one card among several, and
why the name, the icon and the default look borrow nothing from the provider.
The provider seam exists partly so a shipped binary can carry only providers
you are entitled to distribute.

Read [docs/APPSTORE.md](docs/APPSTORE.md) (and [docs/PLAYSTORE.md](docs/PLAYSTORE.md)
for Google Play) before investing in store polish; the
constraint there is not technical.

## Requirements

| | Version |
|---|---|
| JDK | 17+ (21 used here) |
| Android SDK | compileSdk 36, build-tools 36 — optional; the build skips the Android modules without it |
| Xcode | 15+ with the watchOS platform, for the Apple targets |
| Python | 3.9+ for the capture tooling |

## Licence

MIT — see [LICENSE](LICENSE). Not affiliated with, endorsed by, or connected to
Benefit Systems.
