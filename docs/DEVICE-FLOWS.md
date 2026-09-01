# MultiSport Clone — Device-Identity, Migration & Setup: Flows, What Shipped, What's Left

*Source of truth: six decompiled traces of `Bsi.App.Mobile` + the current clone (`open-multisport`). Every method name below is real. Operations that mutate the real MultiSport account are marked **[MUTATES REAL ACCOUNT]**.*

---

## PART 1 — FLOWS (state machines)

Two device identities matter throughout. The official app keeps a **local per-install GUID** (`AppInstallationInfo.GetInstallationId()`, Preferences key `AppInstallationId`) and reads the account's **remote registered GUID** (`CardData.CurrentVAPhoneInstallationId`, from `Card/GetUserCardDetails`). Almost every state below is `local == remote ?`. The clone has no local install GUID in that role — it *impersonates* the registered device by seeding its check-in code from the remote `currentVAPhoneInstallationId` directly.

### (a) Login → device-match decision → card vs setup

```
LoginViewModel.PerformLogin
  └─ ApiClient.LoginAndSaveCredentials  (POST connect/token)          ── clone: MultisportProvider.signIn → tokenPath
        success ─┐
                 ├─ CheckIfLastDeviceRegistrationIsMatching()
                 │     └─ ApiClient.CheckMatchingLastDeviceRegistration (POST Register/CheckMatchingLastDeviceRegistration)
                 │           body PhoneInstallationId = AppInstallationInfo.GetExistingInstallationIdOrNull()   ← LOCAL id (nullable, no generate)
                 │           returns { HasActiveRegistrations, IsMatching }   (server compares, client only reads)
                 │
                 └─ IsDeviceRegistrationProblematic
                       temporaryProblems ................ InternetAccessErrorPage + AbortLoginAndClearAllUserData
                       HasActiveRegistrations && !IsMatching → PromptDeviceSwitchConfirmation (ConfirmDeviceSwitchPopupPage)
                             Continue → FinishLogin()      (login proceeds; does NOT re-register the device)
                             Cancel   → AbortLoginAndClearAllUserData
                       else (matching / no active reg) ... FinishLogin()
```

`FinishLogin → LoginSaga.LoginSucceeded` decides **navigation**, and it is *not* a GUID comparison — it is the persisted onboarding flag `OnboardingState.IsFinished()` (`onbording.v1`):

```
OnboardingState.IsFinished()      → ///MyCard          (card tab)
else + notification perm needed   → NotificationPermissionRequest
else + differentUser/first login  → StartAfterLoginStep()   (run SETUP)
else                              → Resume()                (resume SETUP mid-way)
```

The **card-vs-setup *render*** decision is separate and happens on the card page, `MyCardPageViewModel.LoadCardData`, ordered:

```
not logged in .................................. LoggedOut
temp failure / null card ....................... NoCardData
HasNoCardOrdered() ............................. OrderRefused | CardNotOrdered
CardData.IsVirtualAccessConfiguredOnThisInstallation(GetInstallationId())
    CurrentVAPhoneInstallationId == localGuid → VirtualCard    (QR)
    else (null OR different) .................. NonVirtualCard  (plastic + "Set up your virtual card")
```

`GetCurrentPhoneInstallationForUser` is defined in `ApiClient.cs` but **has zero callers** — dead in the shipped app. (The clone wires it as `currentInstallation()`; safe to leave unused.)

### (b) Not-matching / migrated behaviour (the app has **no** dedicated migrated state)

When the card is Active+ordered but `CurrentVAPhoneInstallationId != localGuid`, `LoadCardData` collapses into the **exact same `MyCardState.NonVirtualCard`** used for a member who never set up a virtual card:

```
CurrentVAPhoneInstallationId == null       → NonVirtualCard   (never configured)
CurrentVAPhoneInstallationId == localGuid  → VirtualCard
CurrentVAPhoneInstallationId != localGuid  → NonVirtualCard   ← "migrated", indistinguishable
```

Consequences in the shipped app: QR hidden (`ShowVirtualCard=false`; second guard `VisitCodeGenerator.IsQrCodeGenerationPossible()` returns `remote==local`=false), generic "Set up your virtual card" CTA shown, **photo untouched** (loaded from local `UserPhotoStorage` regardless), **no logout**, **no migrated-specific API call**. Recovery is implicit: re-run VC setup (which re-binds via `AssignVirtualAccess`). The only place a "device changed" is ever *named* to the user is the login-time `ConfirmDeviceSwitchPopupPage` in (a).

### (c) Setup + AssignVirtualAccess ordering **[MUTATES REAL ACCOUNT]**

Page order (`OnboardingStatusV1.CurrentPageCompleted`): `CardInYourPhone → NewPhone → SmsAuthentication → ChoosePhoto → AdjustPhoto → PhotoPreview → FinishSetup`. The device-id writes:

```
SmsAuthenticationViewModel.ConfirmSmsVerificationCode
    → POST Register/ConfirmSmsVerificationCode { PhoneInstallationId = GetInstallationId(), DeviceInfo, VerificationCode }
      ── REGISTERS this localGuid+device to the account (the "last device registration" (a) later reads)

PhotoPreviewViewModel.SubmitPhotoChangeAsync   (Confirm button; ORDER IS PHOTO-FIRST, THEN DEVICE-ID)
    1. installationId = AppInstallationInfo.GetInstallationId()            ← LOCAL id
    2. POST Register/SubmitPhotoChange { PhoneInstallationId }             ── record only, NO image bytes
    3. UserPhotoStorage.MakeTempUserPhotoFinalAndMarkAsUnverified()       ── LOCAL commit + optimistic Unverified
    4. if (OnboardingState != null):                                      ← gate: change-photo path SKIPS this
         POST Card/AssignVirtualAccess { PhoneInstallationId }            ── FLIPS account currentVAPhoneInstallationId → this device
             Status == InstallationNotActive(3) → VirtualCardConfiguredOnDifferentInstallation ; return
             Status OK(1) → OnbordingEvents.SendOnbordingFinished()
    5. GoToNextPage() → FinishSetup
```

Net binding chain: **SMS-confirm registers the id → SubmitPhotoChange → AssignVirtualAccess moves virtual-access to it.** After this the next `GetUserCardDetails` returns `currentVAPhoneInstallationId == localGuid`, flipping (b) back to `VirtualCard`. `AssignVirtualAccessStatus = { OK=1, InvalidParameters=2, InstallationNotActive=3, TemporaryProblem=999 }`.

### (d) Skip behaviour (zero network, zero mutation)

```
VirtualCardSwitchOrSetupViewModel.Skip()  → IsSkipModalVisible=true   (no API, no nav)
  modal "Cancel configuration" → AbortOnboarding → OnboardingState.Abort()
     status.Aborted = true ; PersistState()   (local Preferences "onbording.v1" only)
     AppShell.Initialize("BrowseMap")          (logged-in → Map)
```

Skip makes **no `ApiClient` call**, never calls `AssignVirtualAccess`, and touches **neither** the local `AppInstallationId` **nor** the remote `currentVAPhoneInstallationId`. Card stays `NonVirtualCard` with the "Set up your virtual card" CTA and no QR. Persistence quirk: a cold relaunch honours `Aborted` (no re-prompt), but a fresh *login* gates on `IsFinished()` (ignores `Aborted`) and re-offers setup.

### (e) Logout wipe

```
LogoutCommand.Execute() (online)
  ClearNotificationDeviceToken  → POST Notification/ClearPushNotificationToken { EndUserAccountId }
  NotificationManager.ClearConsents()  (marketing/system consent prefs)
  DeleteAllSecureAppData.Execute(newInstall:false)
      CardDataStorage.Clear() ; UserDataStorage.Clear(false) ; UserPhotoStorage.Clear()
  UserDataStorage.ClearUserCredentials()   ── keeps Login email, blanks password/country/euzAccountId
  ApiClient.Logout  → POST connect/logout
  ClearAuthenticationData()  (in-memory tokens only)
  GoToAsync ///BrowseMap
```

**Survives logout on purpose:** the local `AppInstallationId` (regenerated only at the *next different-user login* via `LoginSaga.DeleteAllUserData → AppInstallationInfo.GenerateNewInstallationId`), the login email, the physical avatar file on disk (`UserPhotoStorage.Clear()` removes only hash keys; the JPEG is lazily deleted later by `GetUserPhoto`'s `euzAccountId`-mismatch guard), and detailed photo-verification status. `ExecuteOffline()` = the local wipes + token clear only, no network.

---

## PART 2 — WHAT SHIPPED (branch `claude/device-setup-generate-mode`)

The five items of the original implementation plan, which used to stand where
Part 3 does now. It was deleted once executed; git history has it if the
reasoning is ever wanted. Where the build differed from it, the build is what
is described here.

| Item | State | Notes |
|---|---|---|
| 1. Block QR **and** avatar when not matching | **Done (both)** | iOS `CardScreen` gates the code, `PhotoVerificationBanner`, `CardSummary` (avatar) and `UsageRow` on one predicate. Android `CardViewModel.apply()` reconciles before publishing state and exposes `SetupState`; its `CardScreen` swaps the code and card details for `SetupPanel`. |
| 2. Logout nulls device id + avatar | **Done** | `CardModel.signOut()` calls `CoreEnvironment.clearDeviceId()`, `AvatarStore.delete`, `WatchAvatar.Cache.delete`. |
| 3. Two login modes | **Done, default flipped, both platforms** | The picker defaults to **generate**, not copy — a deliberate change from the plan: the point is to behave like the real app, one device at a time. iOS has it in developer settings, Android in its new Settings screen. |
| 4. Skip / null tolerance | **Done** | `CheckInCredential.None`; `loadCredential` returns it instead of throwing; the card screen prompts for setup; `doSubmit` refuses without a chosen photo or without a card on this device. |
| 5. Photo pending + account keying | **Done, differently** | Optimistic `UNVERIFIED` lives in the core (`OpenMultisportClient.markPhotoPending`, so it is cached and survives a relaunch offline). The avatar file is still keyed on the provider but **stamped** with the account id, and a load for a different account wipes it — same guard as `GetUserPhoto`, less churn than re-keying the watch wire format. |

### Correction to Part 1c — the photo is not optional in the official app

An earlier revision of this document claimed `AssignVirtualAccess` was gated on
`OnboardingState` rather than on the photo call, and that the card therefore
moved without `SubmitPhotoChange`. **That was wrong.** A second decompile of
`Bsi.App.Mobile.dll` (2026072703) settles it:

```
PhotoPreviewViewModel.SubmitPhotoChangeAsync():
    Guid installationId = await AppInstallationInfo.GetInstallationId();
    if (!IsResponseOkAndHandleErrors(await ApiClient.Instance.SubmitPhotoChange(
            new SubmitPhotoChangeRequest { PhoneInstallationId = installationId }))) { return; }   // ← early return
    bool wasFinalPhotoPreviouslySetUp = await UserPhotoStorage.PhotoIsSetUp();
    if (!(await UserPhotoStorage.MakeTempUserPhotoFinalAndMarkAsUnverified())) { return; }
    if (OnboardingState != null) {                                   // ← the gate, but it is INSIDE, after the return
        var r = await ApiClient.Instance.AssignVirtualAccess(new AssignVirtualAccessRequest { PhoneInstallationId = installationId });
        if (r.Status == AssignVirtualAccessStatus.InstallationNotActive) { VirtualCardConfiguredOnDifferentInstallation = true; return; }
        ...
    }
```

`Card/AssignVirtualAccess` has **exactly one call site in the whole assembly**,
and it sits after that early return. So in the official app a successful
`Register/SubmitPhotoChange` is a hard prerequisite for the card moving.

Two further corrections to Part 1c and 1d while we are here:

- `OnboardingStatusV1.CurrentPageCompleted()` has **no `case "ChoosePhoto"`** —
  calling `GoToNextPage()` there throws. Leaving ChoosePhoto is done by two
  explicit transitions chosen by photo *source*: camera goes straight to
  `PhotoPreview`, gallery goes via `AdjustPhoto`
  (`ChoosePhotoViewModel.GrabMediaFile`). The linear order in Part 1c is the
  gallery branch only.
- The **Skip button on ChoosePhoto and PhotoPreview is not "do the photo
  later"** — it is the abandon-setup button:
  `private async Task Skip() { await RunIfNotBusyAsync(OnboardingState.ShowCancelModal); }`,
  and confirming that modal calls `OnboardingState.Abort()` (sets `Aborted`,
  logs `VCswitch_abandon`, goes to BrowseMap) with **no API call at all**. The
  same pattern is on NewPhone and SmsAuthentication; `AdjustPhoto` has no Skip.
  `Register/SubmitPhotoChange` is never sent with no image chosen — the Confirm
  button's `IsVisible` is bound to `IsValid`, so it is not rendered until a
  face-validated photo is loaded.
- There is **no "skipped" photo status**. `UserPhotoVerificationStatus` has four
  values (Unverified, Verified, Rejected, Reverification); abandoning setup
  writes none of them and discards the temp photo.

### Deliberate deviations

- **The photo step can be skipped, and the app's cannot.** `finishCardSetup`
  takes `submitPhoto`. With it, the run is the app's exactly, gate included: a
  photo the server refuses returns `blockedByPhoto` and the card does **not**
  move. Without it, `AssignVirtualAccess` is called on its own — a route the
  official app has no path to, added so moving a card between your own phones
  need not spend a verification slot or put the card back in review. The setup
  screens say which is which.
- **`checkMatchingDevice()` still sends the remote id.** The plan suggests
  switching it to the local id once the clone owns an installation. It is
  diagnostic only — the gate is `reconcileDeviceBinding` — so it was left alone
  rather than changed without a capture to check it against.
- **No face check on Android.** iOS runs `VNDetectFaceLandmarksRequest` over the
  chosen photo and warns when it finds none. Android has no equivalent without
  adding ML Kit, so its photo step previews without that advisory.

### How to exercise this without a real account

The Demo backend now plays the server (`DemoBackend`, `DemoBackendTest`). Its
credential is MultiSport-shaped, so the device-binding path is the real one.
Developer settings → **Demo backend**:

- **Register card on another device** — the superseded state, phone and watch.
- **Remove card from all devices** — the never-set-up state (`None` credential).
- **Approve / review / reject photo** — the three `PhotoVerificationBanner` states.
- **Refuse the next photo change** — the mid-setup failure that stops a card moving.
- **Reset demo account** — back to a fresh account.

Card setup against the demo takes any phone number and the fixed code the
setup screen names. Nothing in the demo touches a real account.

---

## PART 3 — WHAT'S LEFT (Android and Wear)

The implementation plan that stood here has been executed; Part 2 records what
shipped and where it departed from the plan. What remains is that the Android
and Wear apps are behind the Apple ones, and the device-identity work has just
widened the gap: Android now runs the same generate-mode contract, so the
places it *cannot* follow the phone matter more than they did.

Everything below was checked against the tree, not remembered: 38 gaps were
claimed by a survey of the three surfaces, 3 were refuted on inspection, and
what is left is here. Where an item says Android has nothing, that means a grep
for the call site returned nothing — the shared core usually already exposes
what is needed.

### 0. Blocking everything else

- [ ] **Build it.** Nothing under `androidApp/` or `wearApp/` has been compiled
      since the card-setup work landed — the machine that wrote it has an
      Android SDK without platform 36 and no accepted licence. Expect the first
      pass to be import and Compose-signature fixes, not design changes:
      `sdkmanager --licenses`, then `./gradlew :androidApp:compileDebugKotlin
      :wearApp:compileDebugKotlin`.

### 1. Wear has no custody (this document's subject)

The Apple watch is a peer: the card can be handed to it, it holds its own
credentials, refreshes on its own, and can be revoked. Wear is a mirror that
receives snapshots and nothing else. `WatchSync` already defines the whole
contract; the Wear side reads three of its keys.

| `WatchSync` key | Apple reads it | Wear reads it |
|---|---|---|
| `SNAPSHOT_KEY`, `VERSION_KEY` | yes | yes |
| `REVOKE_KEY` | yes | yes (added with the setup work) |
| `TRANSFER_KEY`, `CREDENTIALS_KEY`, `REGION_KEY` | yes | **no** |
| `CUSTODY_KEY`, `CUSTODY_AT_KEY` | yes | **no** |

- [ ] **Read the custody stamp.** `CUSTODY_KEY` / `CUSTODY_AT_KEY` exist so a
      late-delivered instruction cannot undo a newer one. Wear ignores both, so
      Data Layer reordering can silently resurrect stale state. Cheapest item
      here and the one that prevents a whole class of bug.
- [ ] **Transfer to the watch.** `TRANSFER_KEY` + `CREDENTIALS_KEY` +
      `REGION_KEY`, a `WearFileStore` equivalent of iOS's, and the phone-side
      panel that says the card is on the wrist. This is what makes the Wear app
      useful with the phone at home.
- [ ] **Reclaim, and the 48-hour revoke-after-disconnect rule.**
      `OpenMultisportClient` already has `reclaimToPhone`, `revokeFromWatch`
      and `canRevokeAfterDisconnect`; no Android UI calls any of them.
- [ ] **Pin the card to one watch.** `isForeignWatch` and `recordWatchDeviceId`
      have no Android call sites, and `WearMainActivity` sends `ByteArray(0)` as
      its request body, so the watch never names itself. The Data Layer
      broadcasts to every connected node — a phone paired to two Wear watches
      would hand the card to both. Worse than the Apple side, where
      WatchConnectivity talks to one at a time.
- [ ] **Say "card removed" rather than going blank.** A revoke deletes
      `snapshot.json` and nothing else, so the watch falls through to the
      cold-start empty state — which tells the wearer to open the phone app and
      send the card, exactly the wrong advice after a sign-out revoke.
- [ ] **Get the face onto the wrist.** Wear renders a bare barcode: no photo,
      no holder name, no card status. Not a straight port — the Data Layer needs
      an `Asset` where WatchConnectivity took raw `Data`.
- [ ] **Show the photo-verification warning.** The status is already inside the
      snapshot on disk; this is display work with no protocol change.
- [ ] **A tile or complication.** `OpenMultisportWatchWidget/CardComplication`
      has no Wear counterpart, and glanceability is most of why a watch app
      earns its place at a turnstile.

### 2. Android app parity

- [ ] **Render the card photo.** `AvatarStore` was added for Android and card
      setup writes to it, but nothing ever reads it — `AvatarStore.load` has
      zero call sites, and `CardDetails` draws no image at all. The face is half
      the card at a reader.
- [ ] **Change photo.** `CardViewModel.submitPhotoChange` and
      `photoChangeLimit` exist and no UI calls them: dead API waiting for a
      screen. Setup can attach a photo; nothing can replace one afterwards.
- [ ] **The photo-verification banner.** Android never reads
      `snapshot.photoVerificationStatus`, so a card in review or rejected looks
      identical to an approved one.
- [ ] **Notifications.** No list, no unseen count, no consent switches — the
      core has `loadNotifications`, `unseenNotificationCount`,
      `loadNotificationConsents`, `setNotificationConsents` and Android calls
      none of them.
- [ ] **Region.** `MultisportEndpoints.CZ` is hardcoded;
      `MultisportEndpoints.forCountry` and the first-launch region picker are
      iOS-only. A non-Czech member cannot sign in on Android at all.
- [ ] **Face check on the chosen photo.** iOS runs
      `VNDetectFaceLandmarksRequest` and warns when it finds none. Android has
      no equivalent without adding ML Kit, so a photo that will be bounced can
      be submitted — and a submission is not free.
- [ ] **Fix the countdown, which is a permanent lie.** `CheckInCodeEngine`
      returns `secondsRemaining = 1` for the MultiSport credential, and the
      Android label is driven by that alone — so it reads "New code in 1s"
      forever. iOS has `isLiveCode` and says "‹n›s • Card on this iPhone"
      instead. The render loop wants looking at too: it re-derives an HMAC and
      re-encodes a barcode every second whether or not the code moved, and it
      lives in `viewModelScope` rather than the screen's lifecycle, so it keeps
      running off-screen.
- [ ] **Show the rest of the card.** "Valid until" is the one fact a member
      checks before turning up somewhere and Android does not show it;
      `validUntilMillis`, `activatedAtMillis`, `isVirtualOnly` and
      `loyaltyEnabled` all have zero Android call sites. `status.name` is
      printed raw and uncoloured, so SUSPENDED reads like ACTIVE.
- [ ] **Warn before signing out.** One unstyled tap revokes the Wear card,
      discards this install's device id and deletes the stored face — after
      which the full SMS setup has to be run again to get the card back.
- [ ] **Card screen polish.** No masthead/`AppMark`, no full-brightness while
      the code is on screen (the single most common reason a reader fails to
      scan), no pull-to-refresh, and no "last updated" line — so on a screen
      whose whole job is to be trusted offline, there is no way to tell whether
      the snapshot behind the code is a minute or a week old.
- [ ] **The device-registration diagnostics.** Android shows one line, the
      installation id. `checkMatchingDevice`, `isSmsViaEmailAllowed`,
      `readDeviceBinding` and `credentialDeviceId` have no Android call sites —
      the exact facts needed to work out why a card will not show a code.
- [ ] **Default to MultiSport, not Demo.** iOS defaults to `.multisport`;
      Android defaults to `ProviderChoice.DEMO`, so a first-time user lands on a
      sign-in form wired to the fake backend with no way to tell.

### 3. Smaller things

- [ ] `MainActivity` is one 300-line file holding every composable. It was fine
      when there was one screen; there are now three.
- [ ] `MaterialTheme {}` takes no arguments and `themes.xml` inherits
      `Theme.Material.Light.NoActionBar` — no colour scheme, no dark theme.
- [ ] The Wear app has no "card is on the phone" state because it has no
      custody; when it grows one, it needs the yellow notice its Apple
      counterpart has.
- [ ] The Android `SetupPanel` has no icon, no status line under it and no
      fixed height, so the screen reflows when the panel swaps for the code.

---

### Account-mutation ledger (read before shipping)

What each shipped capability does to the real MultiSport account.

| Capability | Network effect |
|---|---|
| Blocking the code, face and card details when this device is not the registered one | **None** — local render only. |
| Logout nulling the local device id and the avatar | **None** — local files and preferences; `signOut` is still just `POST /connect/logout`. |
| Login device mode **copy** | **None** — read-only impersonation of the registered device. |
| Login device mode **generate**, before setup | **None** — the card simply reads as "not set up here". |
| Card setup, SMS steps | **[MUTATES REAL ACCOUNT]** — a real SMS is sent, and `ConfirmSmsVerificationCode` registers this install against the account. |
| Card setup, **finish with a photo** | **[MUTATES REAL ACCOUNT]** — `SubmitPhotoChange` spends a finite photo-change slot and puts the card in review, then `AssignVirtualAccess` **moves the registration off the official app**, breaking its QR until the member sets it up there again. |
| Card setup, **finish without a photo** | **[MUTATES REAL ACCOUNT]** — `AssignVirtualAccess` only: the card moves, no slot is spent, the existing photo is untouched. No route in the official app does this. |
| Change photo | **[MUTATES REAL ACCOUNT]** — spends a photo-change slot and triggers re-verification, same as the official Change-Photo path. |
| Everything in **Demo backend** developer settings | **None** — `DemoBackend` is an in-process object; no request leaves the device. |
