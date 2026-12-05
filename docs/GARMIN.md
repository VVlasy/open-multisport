# The Garmin watch app

`garminApp/` is a Connect IQ app: Monkey C, built with Garmin's SDK, installed
through the Connect IQ Store or sideloaded over USB. It is the third watch,
after Apple Watch and Wear OS, and follows the same rule as they do (see
[WATCH.md](WATCH.md)): **every watch mirrors the phone.** Once the member has
signed in on the phone, the phone sends the card - and the installation id
the code is drawn from - to every watch it can reach, Garmins included, and
all of them show the same code at the same time. Nothing is handed over
exclusively, nothing comes back. A revoke (the card activated on another
device, or not set up) takes the id away from every watch; a sign-out
clears every watch completely.

The 1.3 betas had a single-device model instead - a hand-off to one watch, a
48-hour lease renewed by attestations, a reclaim that sent the id back, and
the watch signing in to the server itself. All of that is gone; a watch that
still holds keys from it drops them on its first launch
(`Custody.dropRetiredKeys`).

## What is different about a Garmin

| | Apple Watch / Wear OS | Garmin |
|---|---|---|
| link to the phone | WatchConnectivity / Data Layer, system-level, retained "latest value" slot | Connect IQ messages through **Garmin Connect Mobile**; nothing retained, GCM queues what it cannot deliver |
| reliability | the system reconnects on its own | GCM must be running and signed in; the watch app must be open to receive |
| internet on the watch | yes (Wi-Fi / LTE) | not used - the watch never reaches the server |
| QR rendering | ZXing / our Swift encoder | our Monkey C encoder, a port of the Swift one |
| cache | JSON snapshot on disk | `Application.Storage`, a compact dictionary |

Because nothing is retained for it, the watch checks in on every launch
(`request: checkin`), and the phone answers with its state as it is now: the
sync, the revoke, or the sign-out. That is how a watch that slept through a
sign-out still hears of it - the next time its app opens near the phone.

## The screen

One tall page that scrolls, laid out as the Wear OS app's. At rest: the
clock in the strip above, the code as large as the circle takes (the
inscribed square) on a white panel, redrawn from the clock every three
seconds - or, with no code to show, the sentence saying why. Below that, a
scroll or a tap away, the profile as Wear draws it: the member's photo
beside the holder's name and the number, the card's art beside its status
and plan, and the visits left this period. A tap on the upper two thirds
of the screen brings the code back, on the lower third the profile; the
select key goes to whichever is not showing; the finger drags, a flick
carries on, the up and down keys move a page, all eased by
`WatchUi.animate`; the menu key asks the phone for the card afresh - or,
with the phone's developer mode on, opens a menu: the refresh, and a status
page with what the watch holds and when the phone last spoke. A tap on the
photo shows it the size of the screen, for the person at the desk comparing
it with a face, and a tap anywhere, any key, or five seconds puts it away.

Nothing heavy runs inside a screen update. A real watch kills a callback
that runs long (the simulator does not), so the QR encode and the photo's
painting are jobs stepped from a 50 ms timer, each step a bounded piece
of work, while the last finished result stays on screen (`QrCode.mc`,
`Avatar.mc`).

## The protocol (version 4)

Messages are Connect IQ dictionaries. The shapes live in one place,
`GarminSync` in the shared core, so both phone apps build identical messages
and the watch (`PhoneLink.mc`) reads one shape. Every stamp is a decimal
**string** of epoch millis: the two phone SDKs disagree on how 64-bit numbers
cross the bridge, and a stamp that arrived truncated would read as 1970.
The Garmin protocol has its own version, separate from `WatchSync`'s; a
watch refuses a newer one and keeps what it has.

Phone → watch:

| message | keys | when |
|---|---|---|
| sync | `custody: PHONE`, `custodyAt` (the phone's *stored* stamp), `card {number, plan, holder, active, cardServiceId, countryCode, countryWindId}`, `credential {cardServiceId, installationId, countryCode, countryWindId}`, `lang`, and the details below | every refresh whose snapshot may reach the wrist, and the answer to a check-in. An unchanged sync is broadcast at most every 30 minutes, because GCM queues each one for a closed watch app; the check-in answer goes regardless |
| (details) | `cardStatus`, `photoStatus`, `visitsUsed`, `visitsRemaining` on every sync | the profile's small print. A rejected or unchecked photo withholds the code, as on the other watches |
| (media) | `photo`, `photoW`, `photoH`, or `art`, `artW`, `artH`, each alone with `protocol` | the member's photo (96x96) and the card's art (90x58), raw RGB332 pixels, once the watch's statement says `hasPhoto` or `hasArt` is false. Never with the sync: the pictures are 15 KB, the better part of a minute over the link |
| (developer) | `developer: Boolean` on every message | the phone's developer mode, the gate for the watch's status page |
| revoke | `custody: REVOKED`, `custodyAt` (fresh), `reason` (`CARD_ELSEWHERE` or `NOT_SET_UP`), `lang` | the card was activated on another device, or is not set up. The watch deletes the id and keeps the face to explain why it is dark |
| sign-out | `custody: SIGNED_OUT`, `custodyAt` (fresh) | the account is gone; the watch keeps nothing |

Watch → phone, one shape for everything (`request: checkin | ack | snapshot`):
`protocol`, `device`, `custody`, `custodyAt` (the newest stamp applied),
`custodyChanged`, `hasPhoto`, `hasArt`.

The stamp guard is the same as on the other watches: a message older than
the newest applied is dropped - except that a sync with the same or an
older stamp still refreshes the card's details while the watch is already
showing it, because syncs carry the stored stamp and are state, not news.
A revoke or a sign-out carries a fresh stamp, so it always beats the syncs
before it.

`Custody.canShowCode()` is `custody == PHONE && id held && card held && no
photo hold`. There is no lease: a watch that never meets the phone again
keeps the code until it does.

## Glance and photo

A watch app can sit in the glance loop, and this one does (`CardGlance.mc`,
marked `(:glance)` with the few strings it uses): the app's name, and under
it whether the card is ready and what is left this period, read straight
from Storage. The app's `onStart` does nothing because it runs for the
glance too; the link is made with the full app's view.

The photo is raw pixels because a Connect IQ app has no image decoder and
the SDKs carry byte arrays; the watch paints it into an off-screen bitmap a
few rows per timer tick (`Avatar.mc`). Neither phone fetches a photo for the
Garmin's sake: it sends what its card screen has.

## The phone side

Both phones make one verdict per snapshot - `WearLink.reconcile` on Android,
`PhoneConnectivity.reconcile` on iOS - and the Garmin link only carries it
out: their `send`, `sendRevoke` and `sendSignOut` call the Garmin link's
twin of each.

- **Android** - `GarminLink` over the Connect IQ companion SDK
  (`com.garmin.connectiq:ciq-companion-app-sdk`). Binds to Garmin Connect
  Mobile at app start, with no UI; lists GCM's known devices; asks each
  whether the watch app is installed (`getApplicationInfo`); listens for the
  app's messages. The manifest queries the GCM package, which Android 11+
  requires before an app can see it.
- **iOS** - `GarminConnectivity` over the Connect IQ Mobile SDK for iOS
  (`https://github.com/garmin/connectiq-companion-app-sdk-ios`, an
  XCFramework; needs `-ObjC` in Other Linker Flags). iOS has no device list
  API: Settings → Garmin asks GCM to *show device selection*, GCM calls back
  through the app's URL scheme (`openmultisport-ciq`) with the chosen
  devices, and the app keeps them. The SDK is only started once a Garmin
  has been picked, because starting it opens Bluetooth and iOS asks for
  permission then - an Apple Watch wearer never sees that prompt. The
  Info.plist queries the `gcm-ciq` scheme and declares `bluetooth-central`
  so the background refresh's sync reaches the watch.

## Toolchain

See [garminApp/README.md](../garminApp/README.md): the SDK Manager, a
developer key, a JDK. None of it is on CI; the store checklist is
[GARMIN-STORE.md](GARMIN-STORE.md). `build.sh --test` runs the watch's
unit tests in the simulator: the visit code against the Kotlin core's
vectors, the QR encoder against the Swift encoder's output, and the mirror
rules above against the messages `GarminSync` builds.
