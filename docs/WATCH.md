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
| guaranteed instructions | `transferUserInfo` | the same item, stamped; plus `/open-multisport/revoke/<watch>` for a revoke addressed to one watch |
| on-demand pull | `sendMessage(["request": "snapshot"])` | message to `/open-multisport/snapshot/request`, and `wantsSnapshot` on the watch's own state item |
| watch → phone | `transferUserInfo` check-ins | one item per watch at `/open-multisport/watch/<id>`: check-in, hand-off acknowledgement and queued request in one |
| photo and card art | raw `Data` in the context | Data Layer `Asset`s |
| watch cache | JSON file in Application Support | files in `filesDir` (`WearStore`) |

Both transports keep exactly one current value and deliver it whenever the
watch comes up, which is precisely "here is the state of the card". Neither is a
queue, so a burst of refreshes on the phone cannot back up on the watch.

The Android payload includes a `syncedAt` field. Without it the Data Layer
silently drops a byte-identical item, and the watch would never learn that the
card had been re-checked. The keys the Data Layer needs beyond `WatchSync` -
asset names, the state-item path, the target watch of a transfer - live in
`androidCommon/.../WearKeys.kt`, compiled into both Android modules the way
`iosApp/Shared` is compiled into both Apple targets.

On Android the hand-off acknowledgement is the watch's state item: it carries
the newest custody stamp the watch applied, and the phone commits
`transferToWatch` only when a state item with custody `WATCH` at or past the
pending stamp arrives - the same "custody moves when the watch confirms" rule
the Apple pair gets from `didFinish userInfoTransfer`. Both sides also read
the retained items at launch (`getDataItems`), so an acknowledgement or a card
that landed while a process was dead is still found.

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
| **is the watch holding my card and around** | `isWatchPresent` - paired, installed, and reachable *or* checked in within 30 minutes |

## Why the phone does not mirror the code

When the card is on the watch, the phone shows no code at all. That is a
deliberate retreat from something that did not work.

The phone tried to mirror the code "while the watch is nearby", which needs the
phone to know the watch is nearby - and it cannot:

- `WCSession.isReachable` on iOS is true only while the watch app is
  **frontmost**. It goes false seconds after the wrist drops, so it means "the
  watch app is open right now", not "the watch exists".
- The watch's check-in was meant to stand in for it, but a check-in only
  happens when someone opens the watch app. There is no periodic one.

The obvious repair - have the watch check in from a background task - does not
survive contact with the platform:

| | |
|---|---|
| budget | ~1 task/hour for apps **in the Dock**, shared across them; a few per hour only with a complication on the **active** watch face |
| minimum horizon | ~5 minutes; sooner is refused |
| guarantee | none - the system decides, and the frequency is intentionally undocumented |
| watchOS 26 | developers report `scheduleBackgroundRefresh` never firing `handle(_:)` at all; open, unresolved, DTS asked for a sysdiagnose |

So the best case was "roughly hourly, if the user happens to keep the app in the
Dock, on an OS where it may not fire at all". A freshness window built on that
is a coin toss, and the symptom is the worst kind: a code that appears and
disappears for no reason the user can see.

Custody is a fact the phone *does* know, so custody decides. Card on the phone,
the phone shows the code; card on the watch, the watch does. The check-in is
still sent and still recorded - it feeds the 48-hour revoke window and the "last
checked in" line - it just no longer gates anything.

Note the asymmetry is real and not laziness: the **watch** can tell whether the
phone is nearby, because on watchOS `isReachable` means the paired iPhone is in
range rather than frontmost. That is why the watch still hides its code in
mirror mode and the phone does not try to. Wear OS has the same fact from the
other end: a connected node with the phone app's capability means the phone is
in Bluetooth or Wi-Fi range, and the Wear app uses exactly that.

## One registration, one pair

The provider treats the phone and the watch as a single device. A MultiSport
card has exactly one `currentVAPhoneInstallationId`, every visit code either
device draws is derived from it, and the id is public card data that rides
along inside the synced snapshot - which is precisely why the watch can produce
a valid code with nothing but its own clock.

Two consequences fall out of that, and they pull in opposite directions:

- **Nothing stops both devices showing a code at once.** There is no shared
  secret and no per-device key; the signature is the id XORed with the
  timestamp. Custody - transfer, reclaim, revoke - is a rule this app imposes on
  itself so one membership is not used at two turnstiles. It is policy, not a
  constraint the server enforces.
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

The check-in is what makes the third row possible. Once the card is transferred
the watch stops asking for snapshots, so left alone it would never speak to the
phone again: the phone would call it disconnected the moment the display slept,
and `canRevokeAfterDisconnect()` would offer to revoke a watch in daily use
after 48 hours. So the watch sends a `checkin` on every activation, queued
rather than live, and the phone records it against the custody state - in a
background launch too, which is why `recordWatchContact()` is called on the
shared client rather than through a callback the UI installs.

The phone also schedules a `BGAppRefreshTask` so the watch's copy does not go
stale while the phone app sits unopened for days. It is best-effort by
definition - the system decides if it ever runs - so nothing depends on it. For
a `Rotating` or MultiSport credential the watch is fine regardless; it only
matters for the visit counts and for a card whose details changed.

## More than one watch

A phone can be paired with several watches, so the transfer wizard asks which
one gets the card before it confirms. The two platforms get there differently,
because only one of them can see all its watches:

| | Apple | Android |
|---|---|---|
| who is listed | every watch that has spoken to this phone in the last 30 days (`WatchRoster`, in `UserDefaults`) - WatchConnectivity cannot enumerate paired watches | every node with the app's capability, joined to the device id in its `/open-multisport/watch/<id>` item by the item's host |
| name shown | `WKInterfaceDevice.name`, sent with each request | the node's display name |
| reaching the chosen one | only the active watch is reachable. Picking another shows a "switch to it" step that waits until that watch is active, then confirms | every watch receives the item; the one named in `targetDevice` takes it, the rest ignore it |
| which one is active | the id stored in `watchDirectoryURL`, which iOS keeps per paired watch | n/a |

With one watch (or only one heard from) there is no extra step. On Android, a
watch whose app has never run has no device id yet; it is listed but cannot be
chosen until the app is opened on it. On Apple, a watch that was unpaired
lingers in the list for up to 30 days, marked with when it was last seen.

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
whether the card is active; the app is the tap away.

| | Apple Watch | Wear OS |
|---|---|---|
| surface | `CardComplication` (accessory widget families) | `CardTileService` (a Tile) and `CardComplicationService` (SHORT_TEXT, LONG_TEXT, SMALL_IMAGE, MONOCHROMATIC_IMAGE) |
| what it reads | `SharedCardFace` in the App Group | `CardFaceStore` in the app's files |
| when it redraws | `WidgetCenter.reloadAllTimelines()` from the app | `TileService.getUpdater` and `ComplicationDataSourceUpdateRequester` from the app, never on a clock |

Both apps keep the screen on while the card is displayed.
