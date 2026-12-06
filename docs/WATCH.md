# The watch apps

The watch is the reason this project exists. Everything else is in service of
getting a scannable code onto a wrist in about a second, reliably, at a
turnstile where the phone is in a locker and there is no signal.

## The one rule

**The watch never calls the API.** It renders what the phone last sent it, and
recomputes the code locally from the clock. A watch that has to reach the
network to show a code will fail exactly when you need it - basement gym, dead
phone battery, no LTE model.

That constraint is what shapes the whole design:

```
 phone                                       watch
 ┌────────────────────┐                      ┌───────────────────────┐
 │ refresh from API   │                      │                       │
 │        ↓           │   one JSON blob      │  write to disk        │
 │  CardSnapshot   ───┼─────────────────────▶│        ↓              │
 │        ↓           │  (latest value only) │  render from cache    │
 │  cache + render    │                      │        ↓              │
 └────────────────────┘                      │  tick the clock 1/s   │
                                             └───────────────────────┘
```

## What actually gets sent

One key holding a JSON `CardSnapshot`. Not a diff, not a set of fields - one
self-describing blob, so the watch never has to reason about partial state.
`WatchSync` in the shared module holds the key names and a protocol version;
both sides read them from there so they cannot drift apart.

| | Apple | Android |
|---|---|---|
| transport | `WCSession.updateApplicationContext` | Data Layer item at `WearKeys.CARD_PATH` |
| semantics | one latest value, delivered when the watch next wakes | same |
| guaranteed instructions | `transferUserInfo` | the same item, stamped |
| on-demand pull | `sendMessage(["request": "snapshot"])` | message to `/open-multisport/snapshot/request`, and `wantsSnapshot` on the watch's own state item |
| watch → phone | `transferUserInfo` check-ins | one item per watch at `/open-multisport/watch/<id>`: check-in and queued request in one |
| photo and card art | raw `Data` in the context | Data Layer `Asset`s |
| watch cache | JSON file in Application Support | files in `filesDir` (`WearStore`) |

Both transports keep exactly one current value and deliver it whenever the
watch comes up, which is precisely "here is the state of the card". Neither is a
queue, so a burst of refreshes on the phone cannot back up on the watch.

The Android payload includes a `syncedAt` field. Without it the Data Layer
silently drops a byte-identical item, and the watch would never learn that the
card had been re-checked. The keys the Data Layer needs beyond `WatchSync` -
asset names, the state-item path - live in
`androidCommon/.../WearKeys.kt`, compiled into both Android modules the way
`iosApp/Shared` is compiled into both Apple targets.

Both Android sides read the retained items at launch (`getDataItems`), so a
card or a check-in that landed while a process was dead is still found.

## Neither app has to be open

This is the part that is easy to get wrong, and this project got it wrong once:
the transports above are all background-capable, but only if the session exists
when the payload lands. Both platforms will launch an app *without any UI* to
deliver watch data, and a `WCSession` activated from a SwiftUI `.task` does not
exist in that launch - the scene is never built, the delegate is never set, and
the counterpart's request times out into nothing.

So on Apple, activation happens in the app delegates and nowhere else:

| | activates the session | completes the background wake |
|---|---|---|
| iPhone | `AppDelegate.application(_:didFinishLaunchingWithOptions:)` | iOS does it |
| Watch | `WatchAppDelegate.applicationDidFinishLaunching()` | `WatchAppDelegate.handle(_:)` |

Two rules follow from that, and both are load-bearing:

- **Nothing on the delivery path may reach for a view model.** A background
  launch has no `CardModel`, so `PhoneConnectivity` loads through
  `CoreEnvironment.client`, the one client for the process. When the UI *is* up
  it installs a `snapshotProvider` so the same request also refreshes the
  screen - an optimisation, never the only path.
- **A `WKWatchConnectivityRefreshBackgroundTask` must be completed, but not
  early.** Completing it before `WCSession.hasContentPending` clears truncates
  delivery; never completing it gets the app throttled out of future wakes.
  `WatchConnectivityReceiver.hold(_:)` waits for the session to go quiet, with a
  ten-second deadline so a session that never activates cannot wedge it.

The round trip that needs no UI at all, end to end:

```
 watch (asleep)                                  phone (not running)
 ┌──────────────────────────┐                    ┌────────────────────────┐
 │ requestRefresh()         │                    │                        │
 │  not reachable →         │  transferUserInfo  │  iOS launches the app  │
 │  queue the request    ───┼───────────────────▶│  in the background     │
 │                          │                    │         ↓              │
 │                          │                    │  delegate is already   │
 │                          │                    │  set → load snapshot   │
 │  watchOS wakes the app   │ updateApplication  │         ↓              │
 │  ◀───────────────────────┼────────Context─────┼──  push to watch       │
 │  write to disk           │                    └────────────────────────┘
 │  complete the wake       │
 └──────────────────────────┘
```

`sendMessage` is the fast path when both are awake, and is never the only route
to anything: on iOS `isReachable` is true *only* while the watch app is
frontmost, so anything that depends on it is a feature that stops working the
moment the user lowers their wrist.

That last point is worth spelling out, because it is easy to build a whole
screen on top of the wrong flag. "Is the watch there?" and "can I send it a
live message right now?" are different questions:

| question | what answers it |
|---|---|
| is a watch paired, with the app on it | `isPaired`, `isWatchAppInstalled` |
| is the watch app frontmost this second | `isReachable` |
| **is the watch around** | `isWatchPresent` - paired, installed, and reachable *or* checked in within 30 minutes |

## Every watch mirrors the phone

The card is registered on the phone and stays there. Every watch with the app
gets the same snapshot and shows the same code, with or without the phone
nearby, and the phone shows it too. Nothing moves between devices.

Version 1.2 did it differently: the card lived on one device at a time, and
the member moved it with *Transfer to watch*, *Return to phone* and a 48-hour
*Revoke*. That was dropped in 1.3, because the rule it enforced was never the
server's (see below) and the machinery to enforce it kept failing in ways the
member could see - hand-offs stuck halfway, a code hidden because the phone
could not prove the watch was nearby.

Neither side gates the code on the other being in range, because neither can
know that reliably:

- `WCSession.isReachable` on iOS is true only while the watch app is
  **frontmost**. It goes false seconds after the wrist drops, so it means "the
  watch app is open right now", not "the watch exists".
- A watch check-in only happens when someone opens the watch app. A background
  check-in does not survive contact with the platform:

| | |
|---|---|
| budget | ~1 task/hour for apps **in the Dock**, shared across them; a few per hour only with a complication on the **active** watch face |
| minimum horizon | ~5 minutes; sooner is refused |
| guarantee | none - the system decides, and the frequency is intentionally undocumented |
| watchOS 26 | developers report `scheduleBackgroundRefresh` never firing `handle(_:)` at all; open, unresolved, DTS asked for a sysdiagnose |

So a "phone nearby" or "seen recently" rule built on either would make the code
appear and disappear for no reason the member can see. The check-in is still
sent and recorded - it feeds the "last checked in" line in Settings - it just
gates nothing.

What still blocks the code on a watch is what the phone says outright, stamped
so a stale instruction cannot undo a newer one:

| phone says | watch does |
|---|---|
| `PHONE` (every sync) | mirrors the card and shows the code |
| `REVOKED`, `CARD_ELSEWHERE` | blurs the code: the card was activated on another device |
| `REVOKED`, `NOT_SET_UP` | blurs the code: the card is not set up on this phone yet |
| `SIGNED_OUT` | drops the card, the photo and the art |

plus a rejected or unverified photo, which the watch withholds on its own (see
`WatchCardModel.isPhotoUnvalidated`). All of it meets in one place on each
watch, `WatchCardModel.canShowCode` (Wear OS and watchOS alike). A freshness
rule - "only while the phone confirmed the card within the last N days" - would
go there and nowhere else; the stamp of the last `PHONE` instruction is already
on disk to measure it from.

### Upgrading from 1.2

A 1.2 phone could have left its stored state at `WATCH` (card handed to a watch)
or `REVOKED`. On first read, 1.3 turns either into `PHONE` with a fresh stamp,
so the next sync outranks anything a 1.2 watch was last told and the watch
mirrors again. A 1.3 watch treats a `WATCH` instruction from a 1.2 phone as
`PHONE`, ignores the old "transferred" flag, and deletes what it kept to run on
its own - the account credentials, the region, its own API session and the
device it last saw the card on.

## One registration, one pair

The provider treats the phone and the watch as a single device. A MultiSport
card has exactly one `currentVAPhoneInstallationId`, every visit code either
device draws is derived from it, and the id is public card data that rides
along inside the synced snapshot - which is precisely why the watch can produce
a valid code with nothing but its own clock.

Two consequences fall out of that, and they pull in opposite directions:

- **Nothing stops both devices showing a code at once.** There is no shared
  secret and no per-device key; the signature is the id XORed with the
  timestamp. 1.2 imposed a one-device rule on itself (transfer, reclaim,
  revoke); it was policy, not a constraint the server enforces, and 1.3 drops
  it - the phone and every watch show the same code.
- **When the card is activated elsewhere, both devices are the old device.**
  The server starts reporting a different installation id, and an app that
  simply followed it would keep minting codes on a phone the member has already
  replaced. `DeviceBinding` is what stops that: the first snapshot adopts
  whichever id the server reports, and a later change marks the pair superseded
  - the phone stops showing its code and sends the watch a revoke, together.
  Re-activating on this phone brings the registration back and lifts it; nothing
  else does, because a supersede a refresh could shrug off would not be worth
  having. Signing out forgets the binding entirely, so the next sign-in adopts
  cleanly.

The watch sends a `checkin` on every activation, queued rather than live, and
the phone records it for the "last checked in" line - in a background launch
too, which is why `recordWatchContact()` is called on the shared client rather
than through a callback the UI installs.

The phone also schedules a `BGAppRefreshTask` so the watch's copy does not go
stale while the phone app sits unopened for days. It is best-effort by
definition - the system decides if it ever runs - so nothing depends on it. For
a `Rotating` or MultiSport credential the watch is fine regardless; it only
matters for the visit counts and for a card whose details changed.

## Why the code can advance without the phone

`CheckInCodeEngine.render(credential, now)` is pure. Given a `Rotating`
credential it derives the current digits with HMAC, so the watch produces a new
valid code every period, forever, with no phone and no network. Given a
`Static` one, the code simply never changes. Only an `Issued` credential - one
the server mints with an expiry - makes the watch dependent on the phone, and
in that case the watch shows an "Expired" state and a refresh button rather
than a code that would be rejected at the reader.

Which shape you get is a property of the real API, and is what capture step 5
(Airplane Mode) determines. If MultiSport turns out to issue short-lived codes,
these are the options, in order of preference:

1. See whether the response carries a seed the client derives from. If it does,
   the credential is really `Rotating` and everything above applies.
2. Have the phone refresh in the background and push a new snapshot ahead of
   expiry. Works while the phone is nearby and awake.
3. Accept phone-dependency, and make the watch UI honest about it.

## Rendering the code

Android uses ZXing (`BarcodeRenderer`), shared by the phone and the watch so
both draw from the same code path.

Apple draws QR with `QRCode`, our own encoder, and everything else with Core
Image (`CodeRenderer`).

**Settled:** watchOS has no Core Image. Not a thinner filter set - the framework
is absent from the watchOS SDK entirely, at every deployment target, so
`CIQRCodeGenerator` is unreachable there and the watch used to fall through to
"Cannot draw QR here" for every symbology. `QRCodeEncoder.swift` is a pure-Swift
ISO/IEC 18004 encoder (versions 1-40, numeric/alphanumeric/byte mode) with no
dependency beyond Foundation, so the watch draws its own code with nothing but
the clock. The phone uses it too, so both screens show identical modules.

MultiSport's payload is digits, `.` and `:`, which is entirely inside the QR
alphanumeric alphabet: it packs at 5.5 bits per character instead of 8, so a
150-character visit code lands at version 6 (41x41) rather than version 8
(49x49). That is a real difference on a 41mm screen.

The other symbologies still go through Core Image, so on the watch `CODE_128`,
`PDF_417`, `AZTEC` and friends fall back to showing the payload as large text.
If one of them ever becomes the symbology that matters, the options are to
encode it in Swift the same way or to render on the phone and ship the image -
the latter costs the offline rotation property, so prefer the former.

## Things that decide whether this feels good

- **Screen brightness.** The most common reason a reader will not scan is a dim
  screen. The phone app raises brightness on the card screen and restores it on
  exit. On the watch, raise-to-wake brightness is usually enough, but test it.
- **Time to code.** The watch reads its cache before WatchConnectivity has even
  activated, so the card is on screen at launch rather than after a spinner.
- **Clock skew.** A rotating code depends on the watch clock being right. Apple
  Watch and Wear OS both sync time from the phone, so this is rarely a problem,
  but if codes are rejected intermittently, suspect skew first and consider
  accepting the neighbouring time step.

## On the face

Both watches put the card one tap from the face, and both keep the code off
it - a face is rendered where anyone can read it over your shoulder, on a
budget the system controls, so a code there would be a small leak and often
stale. What the face gets is the card art, the plan, the masked number and
whether the card is active; the app is the tap away. The small round families
(circular, corner) show the card art alone, tiny, so the complication is
recognisable among the other glyphs; the app's mark only stands in until art
has arrived. Where a label is drawn it reads "Multisport" - the full name did
not fit a corner.

| | Apple Watch | Wear OS |
|---|---|---|
| surface | `CardComplication` (accessory widget families) | `CardTileService` (a Tile) and `CardComplicationService` (SHORT_TEXT, LONG_TEXT, SMALL_IMAGE, MONOCHROMATIC_IMAGE) |
| what it reads | `SharedCardFace` in the App Group | `CardFaceStore` in the app's files |
| when it redraws | `WidgetCenter.reloadAllTimelines()` from the app | `TileService.getUpdater` and `ComplicationDataSourceUpdateRequester` from the app, never on a clock |

Both apps keep the screen on while the card is displayed.
