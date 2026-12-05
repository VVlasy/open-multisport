# Roadmap

## Where the project is

Done and verified:

- Shared Kotlin core, 35 passing tests, including the RFC 4226/6238/4648/4231
  vectors that prove the offline code derivation is correct
- `DemoProvider` - the whole app runs, phone and watch, with no backend
- Android and Wear OS apps at parity with the Apple ones (September 2026):
  card, setup, photo change, notifications, settings, six languages, the
  same phone-to-wrist sync (every watch mirrors the phone since 1.3), a Tile
  and a complication
- Capture toolkit: mitmproxy addon, analyser and replay, exercised end to end
- iOS and watchOS apps written, with an XcodeGen project

Not done:

- The MultiSport API itself. `MultisportProvider` has real request, DTO and
  mapping code, but the endpoint paths are placeholders pointing at an
  `.invalid` host until a capture fills them in.
- **Nothing Apple-side has been compiled.** The Swift was written in a Linux
  container with no Xcode, so treat `./scripts/gen-xcode.sh` as the first real
  test of it and expect to fix compile errors - most likely around Kotlin/Native
  interop names.

## Phase 1 - see it run (an hour, on the Mac)

```bash
./scripts/bootstrap-macos.sh
./scripts/gen-xcode.sh
open iosApp/OpenMultisport.xcodeproj
```

Run the phone app in the simulator, then the watch app. The demo provider gives
you a rotating code that ticks down on both. This is where any Swift compile
errors surface - nothing in `iosApp/` has been through a compiler yet.

Then fix what the compiler finds, and check the open item in
[WATCH.md](WATCH.md): which barcode generators actually exist on watchOS.

## Phase 2 - map the API (an evening)

Follow [SNIFFING.md](SNIFFING.md). The output you want is
[API-NOTES.md](API-NOTES.md) filled in, especially the check-in code section -
those answers decide how well the watch can work.

Then fill in `MultisportEndpoints`, adjust the DTO field names to match what
you observed, and work through the `TODO(sniff)` markers in
`MultisportProvider`.

## Phase 3 - make it good on the wrist

Done on both watches: a face complication, a Wear OS Tile, and the screen kept
awake while the code is displayed. Left:

- Handle the expired-code state honestly if the API turns out to issue
  short-lived codes

## Phase 4 - the rest of the app

Features from the original app worth replacing, roughly in order of how much
they are missed:

- Club/facility finder with a map and "what does my plan cover here"
- Reservations, if the API exposes them
- Multiple cards / family members
- Widgets on both platforms

## Phase 5 - distribution

Read [APPSTORE.md](APPSTORE.md) before spending effort here; the constraint is
not technical.

## Known risks

| Risk | Mitigation |
|------|------------|
| The API changes without warning | DTOs are lenient and nullable, failures surface as messages; keep the change log in API-NOTES.md |
| The app pins its certificate | see SNIFFING.md §7; the host list is still obtainable |
| Codes turn out to be server-issued and short-lived | the watch degrades honestly; see WATCH.md for the three options |
| watchOS lacks a barcode generator you need | render on the phone and send the image; costs offline rotation |
| App Store rejection under 5.2.2 | ship generically, or get permission - see APPSTORE.md |
| R8 cannot parse Kotlin 2.4 metadata | AGP 8.13's bundled R8 logs "An error occurred when parsing kotlin metadata" on `assembleRelease`. The build succeeds and `androidApp/proguard-rules.pro` carries the full kotlinx.serialization keep rules, which was verified by checking the release APK's dex for the generated serializers. Revisit when AGP catches up. |
