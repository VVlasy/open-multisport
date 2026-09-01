# What remains

Three workstreams, in the order they are worth doing. The first two need only
what exists today; the third is gated on a paid Apple Developer membership.

A fourth lives elsewhere: **Android and Wear are behind the Apple apps**, and
the list is in [DEVICE-FLOWS.md Part 3](DEVICE-FLOWS.md) rather than duplicated
here, because most of it is about the device-identity contract that document
already explains. Nothing under `androidApp/` or `wearApp/` has been compiled
since the card-setup work landed, which is the first item on it.

## 1. Photo change flow — end-to-end test

The flow is built (PhotoChangeScreen: quota check, picker, on-device face
detection, submit, avatar store, watch sync) but has never been exercised
against the real backend, and it is the one flow that cannot be tested
carelessly: **each submission burns a finite server-side quota** and flips the
card to Unverified until a human approves it.

- [ ] Dry pass first: verify the quota/limit endpoint reads correctly and the
      screen renders each limit state (OK, LIMIT_EXCEEDED, TEMPORARY_PROBLEM)
      without submitting anything.
- [ ] Face detection: confirm a photo without a face is refused locally and a
      normal portrait passes, so the quota is never spent on a photo the
      backend would bounce.
- [ ] One real submission, deliberately, when a photo change is actually
      wanted. Verify: OK result, card drops to pending verification, the
      banner and the watch's photo warning both reflect it, and the new photo
      reaches the watch after approval.
- [ ] Rejection path: if the backend rejects, verify the red banner appears
      and tapping it reopens the flow.

## 2. Device transfer flow — test the custody matrix

The custody machinery (stamped instructions, one-watch pinning, confirmed
hand-offs, 48-hour revoke, device-binding supersede) is the most bug-prone
area this project has had. The Kotlin core has tests for the device binding;
the rest has only been tested by using it. Make the matrix explicit:

- [ ] Kotlin tests for `CardTransferState` custody stamps: transfer / reclaim
      / revoke each write a newer `custodyChangedAtMillis`; `isForeignWatch`
      matrix (already partly covered) extended to the stamp rules.
- [ ] On-wrist checklist, run in one sitting:
      - transfer with watch app open → sheet confirms, watch shows code,
        phone shows the on-watch panel
      - airplane-mode phone → watch keeps working; sleep/wake several times
      - reclaim → watch shows the yellow notice, phone shows code again
      - transfer, uninstall watch app, reinstall → first contact gets revoked
        (new device identity), re-transfer works
      - stale retained context: transfer, then force-quit and relaunch the
        watch app repeatedly → custody must not flip back
      - sign out with card on watch → watch revoked, phone signed out
- [ ] The supersede path needs a second registered device (or a captured
      response with a changed `currentVAPhoneInstallationId`) - verify both
      phone and watch lock, and that re-activation lifts it.

## 3. Remote sync (APNs / CloudKit) — when there is a paid membership

WatchConnectivity is proximity-only; today a separated phone and watch cannot
talk at all, by platform design. The transfer already covers the wearer's own
"phone left at home" case, so this workstream buys exactly two things: mirror
mode across networks, and server-driven freshness (pushing a new snapshot the
moment something changes, instead of polling).

Blocked on the $99/year membership - free provisioning cannot hold the push
or iCloud entitlements (and expires weekly regardless, which is reason enough
on its own).

Sketch, in order of preference:

- **APNs silent pushes to the phone** as a freshness trigger: server (or a
  tiny relay) pings, phone wakes in the background, refreshes, updates the
  application context. No card data leaves the existing paths; APNs carries
  only "something changed". Smallest surface, biggest gain.
- **CloudKit private database** as a mirror channel: phone writes the
  snapshot record, watch subscribes. Works across networks, at the cost of
  card data living in iCloud and CloudKit's delivery latency - measure before
  trusting it anywhere near a turnstile.
- Custom relay server: full control, but then there is a server, an ops
  burden, and a privacy story to write. Last resort.

Decide after measuring the CloudKit latency; if it is seconds, APNs-only is
the better shape and mirror-across-networks stays out of scope.

## Open: `ConfirmSmsVerificationCode` returns 500

Card setup fails at the SMS-confirm step against the real backend. Not yet
diagnosed - handing over with the evidence rather than a guess.

What is known:

- The request matches the captured spec in `docs/UI-PLAN.md`:
  `{ PhoneNumber, VerificationCode:int(4), PhoneInstallationId:Guid,
  ProceedWhenPhoneNumberAssignedToDifferentAccount:bool, PhoneName,
  OsVersionNumber, PhoneBrand, PhoneModel }`.
- The server returns a bare **500** with no usable body (`ApiClient` already
  captures up to 500 characters of it and there was nothing to show).
- **The decisive observation:** first attempt 500, second attempt with the
  *same code* returned a clean `InvalidVerificationCode`. Identical payload,
  different outcomes - so the request shape is acceptable. The code was
  *valid* on the first attempt, the server began registering the device, and
  that crashed; the second attempt took the early "code already spent" branch
  and never reached the crashing path.
- Therefore: look at what the server does **after** validating the code, i.e.
  the installation registration - not at the request DTO.

`PhoneInstallationId` has been checked and is **not** null or empty - it is
`CoreEnvironment.deviceId`, generated on first access and persisted. Per
`docs/DEVICE-FLOWS.md` the official app does the same (`AppInstallationInfo.
GetInstallationId()`, Preferences key `AppInstallationId`), so reusing one id
across attempts matches it; a fresh-id-per-setup theory was wrong. The id is
now shown on the code-entry step so it can be read off the screen rather than
assumed.

One difference was found and fixed: `UUID().uuidString` is uppercase, .NET
writes GUIDs lowercase. Irrelevant to `Guid.Parse`, but this app compared the
id to the server's `currentVAPhoneInstallationId` with string equality, so an
id registered here could never equal the one echoed back - reading as "card
is on another device" when it was on this one. Ids are now generated
lowercase and every comparison is case-insensitive. Unlikely to be the 500,
but it removes a variable.

Still to check in the decompiled app: what the confirm call is preceded by
that this app skips, and what the server does after validating the code.

Each attempt spends an SMS code and the endpoint is rate-limited, so blind
retries are expensive - capture with `tools/sniff` and diff against the
official app rather than iterating live.
