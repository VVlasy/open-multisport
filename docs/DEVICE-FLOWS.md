# MultiSport Clone — Device-Identity, Migration & Setup: Flows + Implementation Plan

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

## PART 2 — IMPLEMENTATION PLAN (ordered)

Current clone reality this plan builds on: `MultisportProvider.loadCredential()` seeds `CheckInCredential.Multisport(installationId = dto.currentVAPhoneInstallationId)` unconditionally; `OpenMultisportClient.reconcileDeviceBinding()` adopts that id on first sight and marks `DeviceBinding.isSuperseded` when the server id later changes; iOS runs reconcile on every `model.$snapshot` (`OpenMultisportApp.swift:39`, `AppDelegate.swift:65`, `SettingsScreen.swift:302`) and already shows a `supersededPanel`; **Android `CardViewModel` never reconciles and has no superseded state**; `checkMatchingDevice()` diverges from the app by sending the *remote* id.

### 1. FIX — when the device is not-matching, block QR **and avatar**, show a "card migrated — sign in and set up again" screen

**Why:** iOS blocks the *code* on `isDeviceSuperseded`, but `CardScreen.swift:83` renders `CardSummary` (which contains the avatar via `avatar`, `CardScreen.swift:419`) **unconditionally**, so a superseded device still shows the member's face and card details as if normal. Android shows the full card + QR because it never reconciles. This is the reported bug on both platforms.

- **`iosApp/OpenMultisport/Views/CardScreen.swift`** — in `body`, when `model.isDeviceSuperseded`, render *only* the `supersededPanel` + `supersededLabel` and **suppress `CardSummary`, `UsageRow`, `PhotoVerificationBanner`, and the Transfer-to-Watch button** (the last three are already gated; move `CardSummary`/`UsageRow` inside `if !model.isDeviceSuperseded`). This hides the avatar in the migrated state. Keep the "Check again" / "sign out in Settings" affordances already in `supersededPanel`/`supersededLabel`.
- **`iosApp/OpenMultisport/Views/CardScreen.swift` `CardSummary.avatar`** — while superseded, never fall through to `AvatarStore.load(...)`; the panel replaces the whole face-card block, so this is covered by the point above (no separate avatar branch should remain reachable when superseded).
- **`shared/.../OpenMultisportClient.kt`** — no change to `reconcileDeviceBinding`/`isDeviceSuperseded` logic (correct as-is: adopt-first, sticky-supersede). This is the clone's *improvement* over the official app, which has no migrated state at all (Part 1b).
- **`androidApp/.../CardViewModel.kt`** — port the iOS wiring: (i) after every successful `load`/`reload`, call `client.reconcileDeviceBinding(snapshot)` (mirror `OpenMultisportApp.swift:39`); (ii) add `Status.Superseded` to the `sealed interface Status` and set it when `client.isDeviceSuperseded`; (iii) the Compose card screen must, on `Status.Superseded`, hide the code **and** the avatar/summary and show the same "card moved — activate here again or sign out" panel. Without this, Android keeps drawing a code from a superseded binding.
- **Decide the trigger signal, and unify it.** Two signals exist and disagree: `isDeviceSuperseded` (device-binding reconcile of `currentVAPhoneInstallationId` vs previously-adopted id) vs `checkMatchingDevice()` "Active, not matching" (`SettingsScreen.swift:404`). Because the clone impersonates the registered device, `checkMatchingDevice` currently sends the *remote* id (`MultisportProvider.kt:209`) and will almost always report "matching", so it is the weaker signal. **Recommendation:** keep the card-migrated gate on `isDeviceSuperseded` (it is the one that actually fires when the server id changes), and treat the Settings "Device matching" row as diagnostic only. If you want them to agree, fix `checkMatchingDevice` to send the **local** id (see item 3 mode B) — but note that only becomes meaningful once the clone owns a local install id distinct from the server's.

### 2. Logout nulls the local device id and the avatar

**Why:** the task requires a clean logout. Today `OpenMultisportClient.signOut()` deletes `SESSION/SNAPSHOT/CREDENTIALS/DEVICE_BINDING` but leaves `CoreEnvironment.deviceId` (UserDefaults `deviceId`, the clone's stand-in for `AppInstallationId`) and the avatar files in place, so a re-login reuses the old device identity and shows the previous member's face.

- **`iosApp/Shared/CardModel.swift` `signOut()`** — after `client.signOut()`, also: delete `CoreEnvironment.deviceId` (remove UserDefaults key `deviceId` so `CoreEnvironment.deviceId` mints a fresh UUID next login), and `AvatarStore.delete(for:)` + `WatchAvatar.Cache.delete(for:)` for the provider id. Add a `WatchAvatar` revoke push if a watch is paired.
- **`iosApp/Shared/CoreEnvironment.swift`** — add a `clearDeviceId()` helper (removes the `deviceId` key) so the reset is testable and not duplicated.
- **`shared/.../OpenMultisportClient.kt` `signOut()`** — keep deleting `DEVICE_BINDING` (already correct). The device-id and avatar live on the Swift side, so the null happens in `CardModel.signOut()`; Android's equivalent `CardViewModel.signOut()` should clear its analogous local device-id/avatar stores if/when Android grows them.
- **Fidelity note (not a blocker):** the official app does the *opposite* on plain logout — it **preserves** `AppInstallationId` and regenerates only at the next *different-user* login (`LoginSaga.DeleteAllUserData`), and the avatar JPEG survives on disk until an `euzAccountId` mismatch wipes it. Nulling at logout reaches the same end state (fresh identity + no stale face for the next account) one step earlier, which is acceptable for the clone; just be aware it is a simplification, not a byte-for-byte match.

### 3. Developer setting — two login modes

Add an `@AppStorage("loginDeviceMode")` picker in **`SettingsScreen.swift` `developerSection`** (`SettingsScreen.swift:241`) with two values, read in `CardModel.signIn` (`CardModel.swift:158`).

**Mode A — "Copy the stored device id from the API" (default; current behaviour, READ-ONLY, SAFE):**
- `signIn` proceeds as today. `MultisportProvider.loadCredential()` builds the credential from the server's `currentVAPhoneInstallationId`; the card + QR appear immediately.
- Mutates nothing on the server: the clone presents the code the officially-registered device would present. `reconcileDeviceBinding` adopts that id. This is impersonation and stays entirely read-only.

**Mode B — "Generate a new device id on login" **[MUTATES REAL ACCOUNT]**:**
- On login, mint a fresh local install GUID (a real `AppInstallationInfo`-style id, persisted; `CoreEnvironment.deviceId` is the natural home) and **do not** seed the credential from the server. Instead run the app's new-card setup to move the registration onto that new id:
  1. **SMS device registration** — add `Register/GetSmsVerificationCode` + `Register/ConfirmSmsVerificationCode { PhoneInstallationId = newLocalGuid, DeviceInfo, code }` to `MultisportEndpoints.kt` + `MultisportProvider.kt`. This is the step that makes the new id "active"; **without it, step 2 returns `InstallationNotActive(3)`** (Part 1c).
  2. **`AssignVirtualAccess`** — add `assignVirtualAccessPath()` (`POST Card/AssignVirtualAccess`) + `MultisportProvider.assignVirtualAccess(session, installationId=newLocalGuid)` returning an `AssignVirtualAccessStatus { OK=1, InvalidParameters=2, InstallationNotActive=3, TemporaryProblem=999 }` enum (mirror `PhotoChangeResult` mapping in `MultisportProvider.kt:194`). Neither the endpoint nor the method exists today (`grep` for `assign` returns nothing).
  3. **Photo** — after assign OK, run the photo submit + pending-verification path (item 5). Order to encode: `ConfirmSmsVerificationCode(newGuid) → SubmitPhotoChange(newGuid) → finalize photo locally → AssignVirtualAccess(newGuid) → setup finished`.
- **RISK — state this in the UI and the picker footer, in red:** Mode B **moves the real MultiSport virtual-access registration off the official app onto the clone's generated id.** The user's genuine MultiSport app will then see `currentVAPhoneInstallationId != its localGuid`, collapse to `NonVirtualCard` (Part 1b), and **lose its QR** until the user re-runs setup there. It also consumes a real SMS verification and a finite server-side photo-change slot. Gate Mode B behind an explicit confirmation sheet naming these effects; never make it the default.
- If Mode B is added, also fix `checkMatchingDevice()` (`MultisportProvider.kt:207`) to send the **local** id (matching the app's `GetExistingInstallationIdOrNull()`), so the Settings "Device matching" row and item 1's signal become truthful for a clone that owns its own registration.

### 4. Skip flow — no QR, "set up your virtual card" prompt, no bogus photo call

**Why:** a not-yet-virtualized card has `currentVAPhoneInstallationId == null`; today `loadCredential()` (`MultisportProvider.kt:142`) and `loadPhotoVerificationStatus()` (`:156`) **throw** `ProviderProtocolException` on that null, so the whole snapshot fails instead of showing a setup prompt. The app instead renders `NonVirtualCard` with a CTA and makes **no** API calls (Part 1d).

- **`shared/.../model/Card.kt` / `MultisportProvider.loadCredential()`** — treat a null `currentVAPhoneInstallationId` as *"virtual card not set up"* rather than a protocol error: return a card whose credential is absent (e.g. a `CheckInCredential.None`/nullable credential in `CardSnapshot`) so the snapshot still builds. Do the same null-tolerance in `loadPhotoVerificationStatus` (already returns `null` on null id — keep) and in `submitPhotoChange`/`checkMatchingDevice` guards.
- **`iosApp/.../CardScreen.swift` + `androidApp/.../CardViewModel.kt`** — when the snapshot has no credential, show a "Set up your virtual card" prompt (analogue of `NonVirtualCard`), **not** the `ContentUnavailableView("No card yet")` and **not** the QR slot.
- **No bogus empty call:** never invoke `submitPhotoChange`/`AssignVirtualAccess` for a card with no installation id or when the user has only skipped. `doSubmit` (`PhotoChangeScreen.swift:205`) must remain reachable only from an explicit photo choice; guard `fetchSubmitPhotoChange` so it early-returns if `selectedImage == nil` or the credential is absent (the request carries only `PhoneInstallationId`, so a submit with no chosen photo is exactly the "bogus empty-image" call to avoid).
- **Optional parity:** to mirror the app's `onbording.v1.Aborted`, persist a local "declined setup" flag so the prompt can be dismissed and re-offered on next login. Purely local, no network — matches Skip exactly.

### 5. Photo — reuse-vs-upload and pending-verification

**Why:** the app **always captures a new photo at setup** (no reuse path), stores it **local-only** (`SubmitPhotoChange` carries no bytes), and **optimistically flips the card to Unverified locally** the instant the photo is committed (`MakeTempUserPhotoFinalAndMarkAsUnverified → SetUnverifiedStatusAfterPhotoChange`). The clone matches the local-only + API-first-then-commit shape but diverges on keying, optimism, and a dead remote branch.

- **Optimistic pending-verification** — in **`PhotoChangeScreen.swift `doSubmit()`** (`:205`), on `result == "OK"` set the in-memory snapshot's `photoVerificationStatus = UNVERIFIED` *before* `model.load(forceRefresh:true)`, so the card reads Unverified immediately and offline, matching `SetUnverifiedStatusAfterPhotoChange`. (Surface it via the existing `PhotoVerificationBanner`.)
- **Key avatar per account, not per provider, and wipe on mismatch** — `AvatarStore` (`PhotoChangeScreen.swift:220`) and `WatchAvatar.Cache` (`WatchAvatar.swift:51`) key on `providerId` (a constant `"multisport"`), so two members on one device would share `avatar_multisport.jpg`. The app stamps the file with `euzAccountId` and `GetUserPhoto` deletes it on account mismatch. Re-key both stores on the account id (from `snapshot.member`/card) and add the mismatch-wipe guard in `AvatarStore.load`.
- **Reuse only for display, never to skip capture** — keep `AvatarStore.load` for rendering an already-chosen face (matches the app's display-only reuse), but ensure any Mode-B/setup flow (item 3) always prompts for a fresh photo rather than reusing a stored one.
- **Drop the dead remote-photo branch (optional cleanup)** — `CardScreen.swift:420` prefers `snapshot.card.photoUrl`, but `GetUserCardDetailsDto.userPhotoUrl` is always null for MultiSport (the DTO comment says so). Harmless (falls through to `AvatarStore`), but the remote-first path is unreachable for the real provider and can be removed with `Card.photoUrl`/`userPhotoUrl` if you want the model to stop implying a server face-photo exists.

---

### Account-mutation ledger (read before shipping)

| Change | Network effect on the real MultiSport account |
|---|---|
| Item 1 (block QR+avatar when superseded) | **None** — local render only. |
| Item 2 (logout nulls local id + avatar) | **None** — clears local device id + local avatar files; `signOut` still just `POST /connect/logout`. |
| Item 3 **Mode A** | **None** — read-only impersonation of the registered device. |
| Item 3 **Mode B** | **[MUTATES REAL ACCOUNT]** — real SMS, `AssignVirtualAccess` **moves the registration off the official app**, consumes a photo-change slot, breaks the user's genuine app QR until they re-setup there. Confirmation-gated, never default. |
| Item 4 (skip flow) | **None** — no `submitPhotoChange`/`AssignVirtualAccess`; null-id tolerated locally. |
| Item 5 (photo/pending) | `SubmitPhotoChange` (already present; carries no image) consumes a server photo-change slot and triggers re-verification — same as the official Change-Photo path. Optimistic Unverified and avatar keying are local. |

---

## PART 3 — WHAT SHIPPED (branch `claude/device-setup-generate-mode`)

Items 1–5 are implemented on iOS. Where the build differs from the plan above,
the plan is the older document and this section is the truth.

| Plan item | State | Notes |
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
