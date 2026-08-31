# Architecture

## The shape of it

```
                    ┌──────────────────────────────────────┐
                    │  shared/  (Kotlin Multiplatform)     │
                    │                                      │
                    │  models · providers · code engine    │
                    │  HTTP client · secure-store SPI      │
                    │  snapshot cache · watch payload      │
                    └───┬───────────┬──────────┬───────────┘
        Shared.xcframework          │          │  :shared (AAR / JVM)
        ┌───────────────┴──┐        │       ┌──┴────────────────┐
        │                  │        │       │                   │
┌───────▼──────┐  ┌────────▼─────┐  │  ┌────▼───────┐  ┌────────▼──────┐
│  iOS app     │  │  watchOS app │  │  │ Android app│  │  Wear OS app  │
│  SwiftUI     │  │  SwiftUI     │  │  │  Compose   │  │  Wear Compose │
└───────┬──────┘  └────────▲─────┘  │  └────┬───────┘  └────────▲──────┘
        │ WatchConnectivity │       │       │  Data Layer       │
        └───────────────────┘       │       └───────────────────┘
                                    │
                              same JSON payload
```

One Kotlin module holds everything that is not a pixel. The four UI layers are
native: SwiftUI on Apple, Compose on Android. Nothing is cross-compiled into a
webview or a Flutter canvas, which matters most on the watch, where the native
frameworks are the only ones that exist.

## Why Kotlin Multiplatform

The check-in code has to be derived identically on four platforms, and the
worst possible bug is a watch that shows a code the reader rejects. Writing
that logic once and testing it against RFC vectors (33 tests, `./gradlew
:shared:jvmTest`) beats writing it twice in two languages.

watchOS ruled out the alternatives on its own: Flutter and React Native cannot
target it at all, so a watch app is native SwiftUI in every scenario. The only
question was whether the *logic* behind it is shared or duplicated.

## The core types

Everything hangs off two of them.

**`SportsProvider`** is the seam between the app and a backend. Screens are
written against it, never against MultiSport directly. Three implementations
matter:

| Provider | State | Purpose |
|----------|-------|---------|
| `DemoProvider` | works today | runs the whole app with no backend, so the watch can be built and demoed before a packet is captured |
| `MultisportProvider` | skeleton | real request/DTO/mapping code; needs endpoint paths from the capture |
| yours | — | the interface is small: sign in, card, credential, usage, visits |

**`CardSnapshot`** is everything the card screen needs in one serializable
value. It is at once the on-device cache, the state the UI renders, and the
payload sent to the watch. One type in all three roles is what lets the watch
render with no network: whatever the phone last knew, the watch has.

## The credential, and why the watch design depends on it

`CheckInCredential` has three shapes, and which one the real API uses decides
how good the watch app can be:

| Shape | Watch behaviour |
|-------|-----------------|
| `Static` | perfect - the code never changes, the watch always works |
| `Rotating` | perfect - derived from a seed and the clock, offline, forever |
| `Issued` | limited - the server mints it with an expiry, so a stale watch needs the phone |

`CheckInCodeEngine.render()` resolves any of them against the clock and is pure
and synchronous, so the watch calls it once a second with no coroutines and no
I/O. For the rotating case it runs HMAC-SHA1/SHA-256 written in common Kotlin,
because Kotlin/Native ships no crypto and the watch must derive codes alone.

Determining which shape MultiSport actually uses is the job of the capture -
see step 3 and step 5 of `docs/SNIFFING.md`.

## Storage

`SecureStore` is an interface, not an `expect`/`actual`. On Android the
implementation is `AndroidKeystoreSecureStore` (AES-GCM with a key that never
leaves the Keystore); on Apple it is `KeychainSecureStore.swift`, injected from
Swift. Keeping the Keychain in Swift avoids C interop in the shared module and
puts each platform's storage in the language with the better API for it.

## Failure handling

Every public call returns a value rather than throwing. Kotlin exceptions
crossing into Swift are only catchable when a function is annotated `@Throws`,
and an uncaught one terminates the app - so a backend that changed shape has to
surface as a message on screen, not a crash. `Outcome<T>` is the rich type used
inside Kotlin; `SnapshotResult` and `ActionResult` are the non-generic ones the
UI layers use, because generic Kotlin sealed classes are awkward to cast
through Objective-C.

Some failures are not failures. `FailureReason.NETWORK` with a cached snapshot
resolves to *show the cached card* - being offline is the watch's normal state,
not an error. `AUTH_REQUIRED` is never masked that way, because that one the
user has to act on.

## Module layout

```
shared/                     Kotlin Multiplatform core
  commonMain/               models, providers, code engine, client
  commonTest/               33 tests, incl. RFC 4226/6238/4648/4231 vectors
  appleMain/                Darwin HTTP engine, NSDate clock
  androidMain/              OkHttp engine, Keystore store, ZXing renderer
  jvmMain/                  OkHttp engine - lets the core be tested on any box
iosApp/                     XcodeGen spec + SwiftUI for iPhone and Watch
  Shared/                   Swift used by both Apple targets
androidApp/                 Compose phone app
wearApp/                    Wear OS app
tools/sniff/                mitmproxy addon, capture/analyse/replay scripts
api/observed/               generated endpoint inventory and OpenAPI draft
```

## Building without everything installed

The Android SDK is optional. `settings.gradle.kts` detects it and skips the
Android modules and the shared module's Android target when it is missing, so
`./gradlew :shared:jvmTest` works on a plain JDK box and in Linux CI. Apple
targets are declared everywhere but only compile on macOS.
