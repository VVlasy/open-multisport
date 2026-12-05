# The Garmin watch app

`garminApp/` is a Connect IQ app: Monkey C, built with Garmin's SDK, installed
through the Connect IQ Store or sideloaded over USB. It is the third watch,
after Apple Watch and Wear OS, and the one that forced the custody rules to
become facts rather than policy - see [WATCH.md, "The id goes with the
card"](WATCH.md).

## What is different about a Garmin

| | Apple Watch / Wear OS | Garmin |
|---|---|---|
| link to the phone | WatchConnectivity / Data Layer, system-level, retained "latest value" slot | Connect IQ messages through **Garmin Connect Mobile**; nothing retained, GCM queues what it cannot deliver |
| reliability | the system reconnects on its own | GCM must be running and signed in; the watch app must be open to receive |
| internet on the watch | yes (Wi-Fi / LTE) | **no** - the watch never reaches the server |
| crypto | pure-Kotlin SHA-256 in the shared core | `Toybox.Cryptography.Hash` (API 3.0.0) |
| QR rendering | ZXing / our Swift encoder | our Monkey C encoder, a port of the Swift one |
| cache | JSON snapshot on disk | `Application.Storage`, a compact dictionary |

Two consequences:

- **The watch has to be self-sufficient for a long time.** It holds the
  installation id, draws the visit code from its own clock, and needs the
  phone only to renew the 48-hour lease. Mirror mode (phone holds the card,
  watch shows it while the phone is near) was tried and dropped on the phone
  side: the watch's view of the phone's reach through Garmin Connect -
  `phoneConnected`, plus a check-in the phone answers - was never
  trustworthy enough to vouch for a code. With the card on the phone the
  watch shows the card's face and says where the code is. The watch still
  understands a `credential` on a sync (`Custody.applyMirror`) should the
  phone ever send one again; the phones do not.
- **The phone does the server check for it.** Every refresh while the card is
  out ends in an *attestation* to the watch: `SHA-256(server id)` and the
  time of the refresh. The watch hashes the id it holds and compares. A
  match renews the lease from the refresh time; a mismatch is drift, and the
  code is withheld until the phone sorts the registration out. The id itself
  never crosses the link again after the transfer.

## The screen

One tall page that scrolls, laid out as the Wear OS app's. At rest: the
clock in the strip above, the code as large as the circle takes (the
inscribed square) on a white panel, redrawn from the clock every three
seconds - or, with no code to show, the sentence saying why - and a line
below saying where the card is. Below that, a scroll or a tap away, the
profile as Wear draws it: the member's photo beside the holder's name and
the number, the card's art beside its status and plan, and the visits
left this period. A tap on the upper two thirds of the screen brings the code
back, on the lower third the profile; the select key goes to whichever
is not showing; the finger drags, a flick carries on, the up and down
keys move a page, all eased by `WatchUi.animate`; the menu key asks the
phone for the card afresh - or, with the phone's developer mode on, opens
a menu: the refresh, and a developer page with what the watch holds and a
server test (the watch's own request, run on arrival and on the select
key, with the HTTP code, the outcome and the round trip). The Apple Watch
and Wear OS apps have the same page behind the same gate. A tap on the
photo shows it the size of the screen, for the person at the desk
comparing it with a face - as on the other two watches - and a tap
anywhere, any key, or five seconds puts it away.

Nothing heavy runs inside a screen update. A real watch kills a callback
that runs long (the simulator does not), so the QR encode and the photo's
painting are jobs stepped from a 50 ms timer, each step a bounded piece
of work, while the last finished result stays on screen (`QrCode.mc`,
`Avatar.mc`).

## The protocol

Messages are Connect IQ dictionaries. The shapes live in one place,
`GarminSync` in the shared core, so both phone apps build identical messages
and the watch (`PhoneLink.mc`) reads one shape. Every stamp is a decimal
**string** of epoch millis: the two phone SDKs disagree on how 64-bit numbers
cross the bridge, and a stamp that arrived truncated would read as 1970.

Phone → watch:

| message | keys | when |
|---|---|---|
| transfer | `custody: WATCH`, `custodyAt`, `credential {cardServiceId, installationId, countryCode, countryWindId}`, `card {number, plan, holder, active}`, `verifiedAt`, `fingerprint`, `lang` | the hand-off; the only message that carries the id |
| sync | `custody: PHONE`, `custodyAt`, `card`, `hasInstallationId`, and `credential` while the phone holds the card | the reclaim, after the id came home, every refresh while the phone holds the card (the mirror), and the answer to a check-in |
| (media) | `photo`, `photoW`, `photoH`, or `art`, `artW`, `artH`, each alone with `protocol` | the member's photo (96x96) and the card's art (90x58) for the profile: raw RGB332 pixels, one byte each, from the same sources the phone's own watch gets. Never with the hand-off: the pictures are 15 KB, the better part of a minute over the link, so the card goes first, small, and each picture follows in a message of its own once the watch's statement says `hasPhoto` or `hasArt` is false. A picture-only message is not acknowledged |
| (details) | `cardStatus`, `photoStatus`, `visitsUsed`, `visitsRemaining` on a transfer, a sync or an attestation | the profile's small print, fresh with every refresh |
| (login) | `login: {url, headers, form, tokenField, expiresField}` beside `verify` | the sign-in the watch makes itself when the token in `verify` expires (401, 403): the token endpoint's form POST with the member's credentials, and the fields of the answer. The credentials live in the watch's plain Storage - the member's choice, made in the open |
| (verify) | `verify: {url, headers, idField}` on a transfer, a sync or an attestation | the request the watch may make itself, written by the core's provider (`WatchVerificationRequest`); the token in it is the session's at the time |
| (developer) | `developer: Boolean` on every message | the phone's developer mode, the gate for the watch's developer page: the menu key then opens a menu whose second entry shows what the watch holds and runs its own request to the server, with the HTTP code, the outcome and the round trip |
| revoke | `custody: REVOKED`, `custodyAt`, `reason`, `fingerprint` | 48-hour revoke, card moved elsewhere, not set up |
| sign-out | `custody: SIGNED_OUT`, `custodyAt` | the account is gone |
| attest | `attest: WATCH`, `custodyAt` (the *stored* stamp), `fingerprint`, `verifiedAt` | after every refresh while the card is out |

Watch → phone, one shape for everything (`request: checkin | ack | snapshot`):
`device`, `custody`, `custodyAt` (the newest stamp applied), `hasPhoto`,
`hasArt`, `verifyStatus` (what the watch's own check last got; 401 asks
for a fresh request), `returnedInstallationId` while the reclaim answer is
owed.

The photo is raw pixels because a Connect IQ app has no image decoder and
the SDKs carry byte arrays; the watch paints it into an off-screen bitmap a
few rows per timer tick (`Avatar.mc`), the same way it encodes the code,
because a real watch kills any callback that runs long. Neither phone
fetches a photo for the Garmin's sake: it sends what its card screen has.

The custody stamp guard is the same as on the other watches: an instruction
older than the newest applied is dropped. The attestation is not an
instruction - it carries the stored stamp on purpose - and is handled before
the guard.

## The lease, on the watch

`Custody.canShowCode(now)` is `transferred && id held && verifiedAt within 48h
&& !drift`. `verifiedAt` is set by the transfer (from the snapshot's
generation time) and moved forward by matching attestations; it is never set
from the watch's own clock at arrival, so a late-delivered message cannot
extend a lease past what the phone actually confirmed. Expired, the screen
says "Confirm the card": open the phone app nearby, press the button, and the
next attestation brings the code back.

The watch also checks for itself. A Garmin has no client of its own, but
it can make an HTTP request through Garmin Connect Mobile on the phone,
and the phone hands it the request to make - written down by the core's
provider, URL, headers with the bearer token, and the field the id is read
from (`WatchVerificationRequest`, carried as `verify`). At launch, and on
the menu key, with the phone in Bluetooth reach and at most once a quarter
hour, the watch performs it (`Verify.mc`) and compares: a match renews the
lease from its own clock, a mismatch is drift, a 401 is reported in the
next statement and the phone signs in again and sends a fresh request.
The phone app need not be running for the check; Garmin Connect must be.

The lease moves, then: whenever the watch's own check matches, and
whenever the phone app refreshes the card with the watch in reach - at
launch, on a pull to refresh, and from the background refresh task the
system runs now and then. On iOS the
`bluetooth-central` background mode, with the SDK's state-restoration
identifier, is what lets the attestation reach the watch while the app is
in the background; on Android the SDK goes through Garmin Connect
Mobile, which is always up. The profile shows the lease as "Confirmed
until", 48 hours from the refresh the last attestation came from.

## Glance and photo

A watch app can sit in the glance loop, and this one does (`CardGlance.mc`,
marked `(:glance)` with the few strings it uses): the app's name, and under
it where the card is and what is left this period, read straight from
Storage. The app's `onStart` does nothing because it runs for the glance
too; the link and the check are made with the full app's view.

The photo's standing with MultiSport rides with the small print
(`photoStatus`): a rejected or unchecked photo withholds the code and says
so, with a line on the profile, as the Apple Watch and Wear OS do.

## Reclaim

A reclaim (`custody: PHONE`) moves the held id into an outbox in Storage,
deletes it from the card, and every statement to the phone from then on
carries `returnedInstallationId` - until a sync arrives with
`hasInstallationId: true`, which is the phone saying it accepted the id. The
phone accepts only an id that hashes to the fingerprint it kept.

When the id comes home the phone forgets the Garmin altogether: the holder,
the flags about it, the chosen kind and Garmin Connect's picker memory, as a
fresh install would have it, so the next hand-off asks Garmin Connect which
watch again. A watch
that cannot be reached cannot answer a reclaim, so Settings offers a forced
removal instead of the 48-hour revoke: the card is cleared on the phone, the
watch is told when it next connects, and the member signs out and in again -
MultiSport treats the phone as a new device and asks for the photo again.

## The phone side

- **Android** - `GarminLink` over the Connect IQ companion SDK
  (`com.garmin.connectiq:ciq-companion-app-sdk`). Binds to Garmin Connect
  Mobile at app start; lists GCM's known devices; asks each connected one
  whether the watch app is installed (`getApplicationInfo`); listens for the
  app's messages. The manifest queries the GCM package, which Android 11+
  requires before an app can see it.
- **iOS** - `GarminConnectivity` over the Connect IQ Mobile SDK for iOS
  (`https://github.com/garmin/connectiq-companion-app-sdk-ios`, an
  XCFramework; needs `-ObjC` in Other Linker Flags). iOS has no device list
  API: the app asks GCM to *show device selection*, GCM calls back through
  the app's URL scheme (`openmultisport-ciq`) with the chosen devices, and
  the app keeps them. The Info.plist must query the `gcm-ciq` scheme.
- **The transfer sheet** on both offers a choice when more than one kind of
  watch is available - the platform's own (Apple Watch or Wear OS) and a
  Garmin with the app - and goes straight to the only one otherwise. The
  kind that took the card is recorded with custody (`CardTransferState.
  watchKind`) so the right link carries the attestation, the reclaim and the
  revoke.

## Toolchain

See [garminApp/README.md](../garminApp/README.md): the SDK Manager, a
developer key, a JDK. None of it is on CI; the store checklist is
[GARMIN-STORE.md](GARMIN-STORE.md). `build.sh --test` runs the watch's
unit tests in the simulator: the visit code against the Kotlin core's
vectors, the QR encoder against the Swift encoder's output, and the
custody rules above against the messages `GarminSync` builds.
