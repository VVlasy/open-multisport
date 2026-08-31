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
| transport | `WCSession.updateApplicationContext` | Data Layer `PutDataMapRequest` |
| semantics | one latest value, delivered when the watch next wakes | same |
| on-demand pull | `sendMessage(["request": "snapshot"])` | message to `/open-multisport/snapshot/request` |
| watch cache | JSON file in Application Support | JSON file in `filesDir` |

Both transports keep exactly one current value and deliver it whenever the
watch comes up, which is precisely "here is the state of the card". Neither is a
queue, so a burst of refreshes on the phone cannot back up on the watch.

The Android payload includes a `syncedAt` field. Without it the Data Layer
silently drops a byte-identical item, and the watch would never learn that the
card had been re-checked.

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

Apple uses Core Image (`CodeRenderer`). **Open item:** Core Image ships a
different filter set per platform, and watchOS is the sparse one. Verify on a
real watch which of `CIQRCodeGenerator`, `CICode128BarcodeGenerator`,
`CIPDF417BarcodeGenerator` and `CIAztecCodeGenerator` are actually available -
this could not be checked from a Linux container. `CodeRenderer.image(for:)`
returns nil when a generator is missing and the view falls back to showing the
payload as large text.

If the symbology you need has no watchOS generator, the fallback is to render
the image on the phone and send it in the payload. That costs the offline
rotation property, so only do it for the symbology that needs it.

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

## Worth adding next

- A **complication** on the watch face, so the card is one tap from the face
  rather than from the app list. This is the single biggest usability win left.
- A **Tile** on Wear OS for the same reason.
- Keeping the screen awake while the card is displayed.
