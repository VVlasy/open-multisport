# MultiSport Clone — Device-Identity, Migration & Setup: Flows, What Shipped, What's Left

*Source of truth: six decompiled traces of `Bsi.App.Mobile` + the current clone (`open-multisport`). Every method name below is real. Operations that mutate the real MultiSport account are marked **[MUTATES REAL ACCOUNT]**.*

---

## PART 1 — FLOWS (state machines)

Two device identities matter throughout. The official app keeps a **local per-install GUID** (`AppInstallationInfo.GetInstallationId()`, Preferences key `AppInstallationId`) and reads the account's **remote registered GUID** (`CardData.CurrentVAPhoneInstallationId`, from `Card/GetUserCardDetails`). Almost every state below is `local == remote ?`. In copy mode the clone has no local install GUID in that role — it *impersonates* the registered device by seeding its check-in code from the remote `currentVAPhoneInstallationId` directly. In generate mode (the default) the clone's local GUID is `DeviceIdentity` in the shared core, kept in the keystore rather than preferences, and it **moves to the watch with the card**: after a transfer the phone holds only its SHA-256 and compares that against the remote GUID. See [WATCH.md, "The id goes with the card"](WATCH.md).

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
| 3. Two login modes | **Done, default flipped, both platforms** | The picker defaults to **generate**, not copy — a deliberate change from the plan: the point is to behave like the real app, one device at a time. Both platforms keep it in developer settings. |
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
- **The face check on Android uses the platform's `FaceDetector`,** not ML
  Kit; it is advisory on both platforms and never blocks a submission.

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

## PART 3 — ANDROID AND WEAR OS

The list that stood here - 38 gaps from a survey of the three surfaces - was
executed on 3 September 2026 as the Android port (`feature/android-app`).
Every item is recorded below against what was built, followed by what is
still open, which is now about devices rather than code.

### What shipped

**The phone app** (`androidApp/`) is a screen-for-screen twin of the iPhone
app, written against the same core:

| iOS | Android | Notes |
|---|---|---|
| `CardModel` | `CardViewModel` | Same split: snapshot from the network, code from the clock, and a `Facts` value recomputed whenever custody, the binding or the photo status could have moved |
| `PhoneConnectivity` | `WearLink` | Process singleton, reached from the listener service and the background worker as well as the UI - see [WATCH.md](WATCH.md) for the Data Layer mapping |
| `AppDelegate` + `BGAppRefreshTask` | `OpenMultisportApp` + `RefreshWorker` (WorkManager, 6h) | Keeps the watch's copy fresh while the phone app sits unopened |
| `CardScreen`, `CardSummary`, `UsageRow` | `CardScreen.kt` | Masthead, transfer link, code slot with the blurred / setup / rejected states, photo block with the verification notice, art + number + status + plan + valid until, member since, pull to refresh, "Updated hh:mm", full brightness |
| `CardSetupScreen` | `CardSetupScreen.kt` | The one-screen wizard: hero, checklist, callouts, pinned button, the same cancel semantics |
| `PhotoChangeScreen` + `FaceCheck` | `PhotoChangeScreen.kt` + `FaceCheck` | The face check uses the platform's own `android.media.FaceDetector`, so no ML Kit; advisory only, as on iOS |
| `NotificationsScreen` | `NotificationsScreen.kt` | List, unseen badge derived from the list, mark-read on appearance, consents in Settings |
| `SettingsScreen` | `SettingsScreen.kt` | General, notifications, photo, watch (status panel, actions, connection details), device registration (verdict pill, ten-tap door, diagnostics), developer, demo backend, about, sign out |
| `RegionPickerScreen` | `RegionPickerScreen.kt` | First launch, and again from Settings; `MultisportEndpoints.forCountry` instead of the hardcoded `CZ` |
| `Localization` | `androidCommon/.../Localization.kt` | The same six languages, switchable at runtime, generated from the iOS tables by `scripts/android-strings.py`; the watch mirrors the phone's choice |
| App Review door | `CoreEnvironment.isReviewLogin` | Same credentials, same behaviour |

**The Wear app** (`wearApp/`) is now a peer rather than a mirror-only
receiver. Every `WatchSync` key is read:

- **Custody stamp.** `WatchReceiver.applyCustody` drops anything older than
  the stamp on disk, and reads the stamp before the flags so a crash between
  the two cannot reopen the door.
- **Transfer, reclaim, revoke, sign-out.** The four instructions and the
  three revoke reasons, each with the same on-screen sentence the Apple watch
  uses. Credentials and region land in `WearStore`; a transferred watch
  refreshes against the API on its own through `WatchFileStore`.
- **Acknowledged hand-offs.** The watch writes its own state item; the phone
  commits `transferToWatch` only when that item confirms the stamp. Both
  sides read the retained items at launch, so a process death on either end
  loses nothing.
- **One watch.** The watch names itself with a per-install id in every
  message and state item; a transfer carries the target; a second watch that
  speaks up while the card is out is refused and revoked on a path addressed
  to it alone, so the holder's item is untouched.
- **48-hour rule.** Every check-in and every acknowledgement records contact
  through `recordWatchContact`, and Settings offers the revoke once
  `canRevokeAfterDisconnect` says so.
- **The face on the wrist.** Photo and card art travel as Data Layer assets,
  downscaled by `WatchImages`, cached on disk, and dropped when the card's
  identity changes.
- **Phone presence.** A connected node with the phone app's capability means
  the phone is in range; the same grace-then-spinner-then-away sequence as
  watchOS, and the same phone-gone slot.
- **Tile and complication.** `CardTileService` and `CardComplicationService`
  render from `CardFaceStore` - art, plan, masked number, active - and never
  the code. Redrawn on request when the card changes.
- The photo warnings, the "card removed" states, the language, the screen
  kept on.

### What is still open

- [ ] **Run the custody matrix on a real pair.** The same on-wrist checklist
      as [NEXT.md §2](NEXT.md), on a Wear OS watch paired to an Android phone.
      Emulators need pairing through Android Studio's Device Manager first
      (`scripts/android-emulators.sh` boots and provisions both, but cannot
      pair them); the Data Layer does not connect two unpaired AVDs.
- [ ] **A watch that speaks before any transfer.** The phone pins the holder
      from `lastWatchDeviceId` at transfer time; with two watches paired and
      neither having spoken yet, the first to acknowledge wins and the other
      is revoked on contact. Confirm the sentence it shows reads right.
- [ ] **Translations.** The five non-English tables are generated from the
      iOS ones with the brand words swapped mechanically (iPhone → phone,
      Apple Watch → watch); the declensions need a native reader, and the
      sentences the matcher could not pair are English on Android
      (`scripts/android-strings.py` prints the list).
- [ ] **Play listing.** Nothing under `fastlane/` is Android-shaped yet, and
      the trademark constraint in [APPSTORE.md](APPSTORE.md) applies to Play
      as much as to the App Store.
- `checkMatchingDevice()` still sends the remote id on Android as on iOS -
  diagnostic only, unchanged on purpose.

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
