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

## 3. Remote sync (APNs / CloudKit) — CloudKit mirror BUILT, REVIEWED, DROPPED

The CloudKit private-database mirror was implemented in full and then
deliberately removed the same day - a decision, not an accident, recorded so
it is not relitigated. An adversarial review of the finished channel
confirmed eleven defects, two of them grave: an unguarded publish path could
stamp WATCH custody into the shared record and effectively clone the card
onto every watch on the account, and the silent-push channel was dead
without a background mode nobody had declared. Beyond the bugs, the shape
itself argued against it: a mirror code up to thirty minutes stale near a
turnstile, card data living in iCloud, and delivery the platform never
promises - all to serve a case the transfer flow already covers safely.
**Using the card on the watch without the phone IS the transfer** - custody
handed over on confirmed proximity delivery, exactly once, to exactly one
watch. The watch's away-state says so on screen.

What the exercise left behind, kept: the photo-download completion now goes
through reconcile's custody guards instead of around them (a pre-existing
hole - it could rewrite the retained context mid-hand-off), mirror
snapshots apply forward-only in generated time (replays raced fresh answers
before), and a wake from "away" no longer flashes the code under the
"searching for your iPhone" spinner.

The APNs silent-push freshness trigger below remains the one remote-sync
idea still worth doing.

### Original sketch — for the parts still open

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

## Diagnosed: `ConfirmSmsVerificationCode` returned 500

Card setup failed at the SMS-confirm step against the real backend. Found by
capturing this app and the official one minutes apart on the same account and
diffing them with `tools/sniff/compare.py`. Fixed; kept here because the method
generalises and because two of the four differences were invisible from the
code alone.

The decisive earlier observation was that a first attempt 500'd and a retry with
the *same* code returned a clean `InvalidVerificationCode` — so the code was
valid, the server began registering the device, and that crashed. The capture
then showed the endpoint inventory was identical: **no call the official app
makes that this one skips**. It was the request body all along.

Four differences, all now fixed:

1. **Fields equal to their default were never sent.** `kotlinx.serialization`
   has `encodeDefaults = false` by default, and `ApiClient` did not set it — so
   `phoneBrand = "Apple"`, `proceedWhenPhoneNumberAssignedToDifferentAccount =
   false`, `privacyPolicyAgreementAccepted = true` and
   `marketingContentAgreementAccepted = false` were all absent from the wire
   while the DTOs looked complete. This is the one to remember: the code reads
   correctly and the bytes are wrong. A `phoneBrand` the server dereferences
   while writing the registration row explains a 500 that lands only after the
   code validates.
2. **`osVersionNumber`** was the full dotted version (`26.6.1`); the app sends
   the major component alone. Confirmed in the decompiled app, which cannot
   produce anything else — `SmsAuthenticationViewModel.cs:592`
   `OsVersionNumber = deviceInfo.Version.Major.ToString()`, and the same at
   `NewPhoneViewModel.cs:507` and `LoginViewModel.cs:538`. Harmless if the
   server stores it as text, fatal if it parses it as a number.
3. **`phoneNumber`** was passed through verbatim from the text field
   (`+420 123 456 789`, 16 characters); the app sends digits only with a `00`
   prefix (`00420123456789`, 14). `GetSmsVerificationCode` accepted both — the
   SMS arrived either way — so this only showed up a step later.
   `normalisePhoneNumber` now does it, per region, in the core.
4. **`Content-Type`** lacked `; charset=utf-8`. Almost certainly irrelevant,
   listed for completeness.

Verified live, four captures later. The setup flow now sends exactly what the
official app sends: every shared request is byte-identical apart from the
installation id and the verification code, which are meant to differ, and
every response is 200. Two further wire bugs surfaced on the way and are in
the log — `explicitNulls` dropping a null the server requires, and a half-set
consent pair the app never produces — both caught by
`tools/sniff/compare.py` against the same capture of the official app. The
lesson generalises: the Kotlin can read correctly while the bytes are wrong,
so `ConsentBodyTest` and `NotificationConsentShapeTest` now assert the bytes.

The two calls only this app makes are deliberate: `GetUserPhotoVerificationStatus`
(the app caches the answer locally for 24 hours; asking is how the venue
question got settled) and `/UtcNow` (clock alignment for the rotating code).

