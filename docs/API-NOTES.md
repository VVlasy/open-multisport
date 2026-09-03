# API notes

Living record of what the MultiSport API actually does. `MultisportProvider` is
written against this file; when they disagree, this file is right and the code
needs fixing.

Fill it in from a capture session - see [SNIFFING.md](SNIFFING.md). Until then
every row below is a question, not an answer.

---

## Hosts

| Host | Role | Pinned? |
|------|------|---------|
| `api-mobile.bsinternational.pl` | the app's API — all MultiSport traffic | apparently not; 26 connections were intercepted successfully |

Observed 2026-08-31 (session `20260831-210319`). Benefit Systems' international
API host — note it matches neither "multisport" nor "benefitsystems", which is
why the capture tooling's original default host filter recorded nothing.

The same session logged 12 failed connections to that host alongside the 26 that
succeeded. Those came before the mitmproxy CA was trusted on the phone, so they
are not evidence of pinning — but if failures persist on a clean run with the CA
trusted throughout, revisit [SNIFFING.md](SNIFFING.md) §7. Failures against
Apple and analytics hosts (`gateway.icloud.com`, `app-analytics-services.com`,
`captive.apple.com`) are normal and unrelated — those pin as a matter of course.

## Authentication

OAuth 2.0 password grant against an IdentityServer-style endpoint. Observed
2026-08-31.

- **Login endpoint:** `POST /connect/token`
- **Request shape:** `application/x-www-form-urlencoded` —
  `client_id=euz-user`, `grant_type=password`, `username`, `password`,
  `country_code`
- **Token type:** JWT (~857 chars), returned as `access_token` with
  `token_type` and `scope: euz-user`
- **Token lifetime:** `expires_in: 3600` (one hour)
- **Refresh:** **no `refresh_token` in the response.** Nothing in the capture
  renews a token, so the app appears to re-run the password grant from stored
  credentials. Confirm before designing the provider's session handling — a
  15-minute background/foreground cycle was not part of the captured sequence.
- **Device binding:** `currentVAPhoneInstallationId` (36-char UUID) comes back
  in the card payload, and `POST /api/v1/cz/cs/Register/CheckMatchingLastDeviceRegistration`
  exists, so the account tracks a current device. Whether the token is rejected
  from an unregistered device is untested.
- **Expired-token response:** not yet observed. One `400` on `/connect/token`
  was seen (a failed credential attempt), not an expiry.
- **Logout:** `POST /connect/logout`

## Check-in code

The answers here decide the watch architecture - see [WATCH.md](WATCH.md).

**The code is generated on the device and rotates every few seconds. It keeps
rotating in Airplane Mode.** (Confirmed on device, capture step 5.)

That settles the watch architecture: the phone derives the code from material it
already holds, so the watch can be given the same material and produce codes
itself — no network, no phone, no "unreachable" state in the watch UI. This is
exactly the design `CheckInCodeEngine` and `Totp` were written for; what remains
is the algorithm, not the approach.

- **Endpoint:** `GET /api/v1/cz/cs/Card/GetUserCardDetails`
- **Payload fields:** `cardServiceId`, `cardNumber` (8 digits), `offlineCode`
  (8 digits), `deviceToken` (142-char opaque string), `cardStatus`,
  `cardProductName`, `activationDate`, `currentVAPhoneInstallationId`,
  `euzAccountId`, plus consent and ordering-period flags
- **Server clock:** `POST /UtcNow` returns an ISO-8601 instant with 7 fractional
  digits, e.g. `2026-08-31T19:14:27.6658404Z`. Called 4 times in a short
  session. **An app with a static code has no reason to sync server time**, so
  this is the strongest hint that the displayed code is derived from a clock.
- **Shape:** **rotating, generated on the device.** The code visibly changes
  every few seconds on the card screen, and it keeps changing in Airplane Mode
  with no network at all — so nothing on the wire delivers it.
  A request does fire alongside each change, which looks damning until you time
  it: `POST /api/v2/cz/cs/Notification/GetFailedVisitError` polls on a fixed
  **3.1-second** interval for as long as the card screen is open, and every
  single response is **`204 No Content`** — an empty body cannot be carrying a
  code. It is the "did the gym scanner reject you" poll, running beside the
  code, not feeding it.
  `GetUserCardDetails` is fetched **once** when the screen opens, never again
  while the code rotates. `/UtcNow` is called occasionally (13s and 50s into one
  session), which is the shape of clock-skew correction, not per-code issuance.
- **Derivation:** `deviceToken` (142 chars) is the seed and the device clock,
  corrected by `/UtcNow`, is the counter. **The period and the algorithm are
  still unknown** — "every 5-10 seconds" is an eyeball estimate, and the digit
  count of the displayed code has not been recorded. Nailing this down needs
  (timestamp, displayed code) pairs read off the screen and tested against
  candidate HMAC constructions.
- **`offlineCode`:** 8 digits, byte-identical across three calls a minute apart.
  Static, and *not* the rotating value. Its role is unresolved — a fallback for
  a scanner that cannot do rotating codes is the obvious guess.
- **Symbology:** QR (observed on screen).
- **Renders in Airplane Mode:** **yes.**
- **Changes after a real check-in:** not yet tested (capture step 9).

## Check-in QR — decoded structure (2026-08-31)

The scannable QR is generated on the device and rotates ~once per second. Decoded
from photos (the app blanks it on screenshot; `tools/sniff/decode_qr.py` reads
photos taken with a second camera). The payload is a `.`-separated string ending
in `:`

    01<cardServiceId> . <counter> . <nonce16> . <cc> . <flag> . <sig> :

| field | example (per user) | rotates? | meaning |
|-------|--------------------|----------|---------|
| 0 | `01<cardServiceId>` | no | `01` + `cardServiceId` (a 2-digit country id prefix) |
| 1 | e.g. `639238…` | **yes** | counter, steps by **-3** per refresh, 11 digits |
| 2 | 48 digits | no | 16 bytes as zero-padded decimal triplets — a per-token **nonce**, NOT the deviceToken |
| 3 | `099122` | no | country code as ASCII triplets → `cz` |
| 4 | `1`/`0` | yes | a flag/parity bit |
| 5 | 72 digits | **yes** | ASCII triplets → base64 → **16-byte signature** |

Encoding convention: several fields are bytes rendered as **zero-padded decimal
triplets** (`%03d` per byte). Field 3 = `[99,122]` = `"cz"`; field 5's triplets
spell a base64 string.

**SOLVED — the algorithm (from `Bsi.App.Mobile.MyCard.VisitCodeGenerator`).**
Recovered by decompiling the Android app (a .NET MAUI build; the managed
`Bsi.App.Mobile.dll` lives in the AssemblyStore blob, extracted and read with
ilspy). Reproduced byte-for-byte against all five photographed QRs. **There is
no cryptographic secret.** The QR plaintext is:

    <windId2><cardServiceId> . <counter> . <guid48> . <cc6> . <flag> . <sig> :

- `windId2` — the country's numeric id, formatted `"00"` (Czech = 1 → `"01"`).
  Concatenated directly onto `cardServiceId` (so a Czech field 0 reads `01` followed by the card service id).
- `cardServiceId` — `CardData.CardServiceId` (int) from `GetUserCardDetails`
  (an integer, distinct from the 8-digit card number shown on screen).
- `counter` — `(serverUtcNow ?? DateTime.UtcNow).Ticks / 10_000_000`, i.e. **whole
  seconds since .NET tick epoch 0001-01-01 UTC**. Increments once per second, so
  the QR changes every second.
- `guid48` — the 16 bytes of `phoneInstallationId` (`Guid.ToByteArray()` order)
  each rendered as a zero-padded decimal triplet.
- `cc6` — `EuzAccountTenantCountryCode` chars as triplets (`cz` → `099122`).
- `flag` — `1` if a server time was supplied (from `POST /UtcNow`), else `0`
  (device clock). That is the only reason `/UtcNow` is called.
- `sig` — base64 of `D`, then triplet-encoded. `D` is computed by `CalculateSecret`:

      D = phoneInstallationId.ToByteArray()            // 16 bytes
      N = counter * 10_000_000                          // == floored Ticks
      Nb = little-endian 8 bytes of N
      for each of the two 8-byte halves of D:
          D[half][j] ^= Nb[j]      (j = 0..7)

  So `D = GUID XOR (Nb repeated twice)`. This exactly explains the structure we
  saw before decompiling: `W1,W3` constant (high half of `Nb` barely moves),
  `W0,W2` vary, and `W0 XOR W2 = GUID[0:4] XOR GUID[8:12]` constant.

QR symbology: QRCoder, ECC level **M**, `BitmapByteQRCode` at 5 px/module.
Gate: `IsQrCodeGenerationPossible()` returns true only when
`cardData.CurrentVAPhoneInstallationId == phoneInstallationId` — the code is
bound to the registered virtual-access device.

**`deviceToken` is NOT used for the QR.** The 16/89-byte `deviceToken` halves we
chased are unrelated to check-in (they belong to registration/API auth). The
only inputs the code needs are `cardServiceId`, `phoneInstallationId` (the
`currentVAPhoneInstallationId` UUID from `GetUserCardDetails`),
`EuzAccountTenantCountryCode`, the country's wind id (cz = 1), and the current
UTC second.

**Security implication for the watch.** Because `sig` is just the GUID XORed with
the clock, and the GUID is already present in the QR in the clear, the code is
fully reproducible from data the phone already holds — no server round-trip, no
shared secret. The watch can generate a valid, scannable QR offline given only
the snapshot fields above plus a clock. This is the strongest possible version
of the offline design in [WATCH.md](WATCH.md): a plain generator, not a TOTP/HMAC
engine. (It also means the rotation provides no real anti-sharing protection.)

## Failed-visit poll and photo status — what the official app does (decompile, 2026-09-03)

`POST /api/v2/{country}/{lang}/Notification/GetFailedVisitError` is sent by
`ScanCardViewModel.FailedVisitCallLoop` with an **empty urlencoded body**
(`EmptyBodyUrlEncoded`), every **3 s** for as long as the QR page is open,
paused when the app sleeps. `204` means nothing to report. Anything else is a
`FailedVisitErrorResponse { Title, Content, RegistrationStatus }` — a body has
never been captured, so the wire casing is unconfirmed and the clone's DTO
accepts both. On a body the official app **stops both loops, hides the QR and
draws a red box** with `Title` and `Content` in its place until the page is
reopened or the app resumes, and logs `qr_error` with `RegistrationStatus`.
The clone polls on the same cadence and stop rule (`OpenMultisportClient
.fetchFailedVisit`) but shows the answer as a **dismissable dialog and leaves
the code on screen**.

Photo verification, for the record: `GetUserPhotoVerificationStatus` is a GET
keyed on the local installation id, cached for **24 h**
(`UserPhotoVerificationState`) and re-asked while the answer is not Verified.
It drives one infobox on the card page and an analytics event for Rejected;
it **gates nothing** — the card screen's state and the QR generator both look
only at whether the registered installation matches the local one — and the
app never writes it except optimistically to Unverified after
`SubmitPhotoChange`. The QR carries no photo state (side-by-side photos of
the official app and the clone at the same second decoded to identical
payloads). Whether a desk asks for ID is the facility's process.

## History and limits

- **Visits endpoint:** none seen. No history call appeared in the captured
  sequence — either the screen was not reached or history lives inside another
  payload.
- **Usage/limits:** **not present in this app.** Confirmed on device: there is
  no monthly usage or limit display in the CZ build, so the provider should not
  assume one exists.
- **Other endpoints seen:** `GET /api/v1/cz/cs/Home/GetInitialData`
  (`cards[5]`, `amenities`, `activityModel`, `activitiesGroup`,
  `discountCategories`), `POST /api/v1/cz/cs/Facility/list`,
  `POST /api/v1/cz/cs/Facility/cluster`,
  `GET /api/v1/cz/cs/Home/GetTranslations/cs` (returns `304`, so it is
  ETag-cached), and a family of `api/v2/.../Notification/*` calls that are
  chatter rather than app data.

## Request shaping

- **Base URL:** `https://api-mobile.bsinternational.pl`
- **Path shape:** `/api/v{1,2}/{country}/{lang}/{Controller}/{Action}` — the
  country and language are path segments (`cz/cs` here), not headers, so the
  provider needs both as configuration rather than hardcoding a locale.
- **Auth endpoints are unversioned:** `/connect/token`, `/connect/logout`, and
  `/UtcNow` sit at the root, outside the `/api/v1` tree.
- **Required headers:** not yet probed. `replay.py --drop-header Authorization`
  against a captured call is the test.
- **Rate limits:** none hit.
- **Certificate pinning:** **no.** A clean session recorded 26 intercepted calls
  with zero connection failures against the API host.

---

## Change log

Record what changed when the API moves under you - that is the cost of building
on an undocumented interface, and having the history makes the next break
faster to diagnose.

| Date | What changed | How it was noticed |
|------|--------------|--------------------|
| | | |
