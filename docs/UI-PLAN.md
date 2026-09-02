# OpenMultisport — UI & feature plan

**What exists now.** A Kotlin Multiplatform core (`shared`) drives a SwiftUI iPhone app and an independent watchOS app off one `CardSnapshot`. `MultisportProvider` talks to the live API (`/connect/token` password grant, `GetUserCardDetails`, `/UtcNow`), the on-device QR (`VisitCode`) renders offline on both phone and watch, and username/password + silent re-login on token lapse already work. Card screen shows name, number, status pill, plan; History/Usage degrade to empty (the backend has no such endpoint).

**Guiding principle.** Stay native/stock Apple — SF Symbols, `List`, `Form`, semantic status colors — and let a single subtle **MultiSport blue** `AccentColor` carry the brand. No custom chrome; every screen added should look like it shipped with iOS. Ship read-only/cosmetic value first; keep anything that writes to the real account behind explicit, warned, user-tapped actions and last in line.

---

## Milestone order (value ÷ effort, then risk)

| # | Milestone | Risk | Touches account? |
|---|-----------|------|------------------|
| M1 | Rename → OpenMultisport + subtle blue accent | none | no |
| M2 | Card image / avatar display | none (read-only) | no |
| M3 | Card fields we already fetch but don't show | none (read-only) | no |
| M4 | Photo-verification "pending validation" banner | none (read-only) | no |
| M5 | Notifications: list + unseen count + consent toggles | medium | list/count read-only; **consents + mark-read write** |
| M6 | Photo upload (change real photo) | **RISKY** | **yes — burns a quota, triggers re-verification** |
| M7 | SMS / virtual-access / device-switch | **DANGER** | **yes — can break real check-in** |
| Later | Discovery (facilities/amenities/discounts/metadata) | none (unauth, read-only) | no |

---

## M1 — Rename to "OpenMultisport" + subtle blue accent

Pure branding — see the **Branding & rename** section below for exact edits. Zero endpoints, zero risk, highest visibility. Do this first so every subsequent screenshot already reads "OpenMultisport."

- **Kotlin core:** none.
- **iOS:** `iosApp/project.yml` (both targets' `CFBundleDisplayName`), `RootView.swift` sign-in title, both `AccentColor.colorset/Contents.json`.
- **Watch impact:** watch app's display name + accent change too (shares the same `project.yml` target and its own `AccentColor.colorset`).
- **Verify (Simulator):** build the `OpenMultisport` scheme; Home screen label reads "OpenMultisport", tab bar / buttons / spinners tint to the new blue in both light and dark. No account or device needed.

---

## M2 — Card image / avatar display

Note the real shape first: **`CardImagePath` is the plastic-card artwork thumbnail (a remote URL), not a face photo.** The face avatar is a **local-only** image (never uploaded; there is no server field). So the safe, read-only win here is showing the artwork; the avatar is a local slot that renders whatever the user has stored (nothing until M6).

**(a) Endpoint / fields** — reuse `GET /api/v1/{c}/{l}/Card/GetUserCardDetails` (already called). New field: `CardImagePath: string`.

**(b) Kotlin core**
- `provider/multisport/MultisportDtos.kt` → `GetUserCardDetailsDto`: add `val cardImagePath: String? = null`.
- `model/Card.kt` → `Card`: add `val imageUrl: String? = null`.
- `provider/multisport/MultisportProvider.kt` → `loadCard()`: set `imageUrl = dto.cardImagePath`.
- `model/CardSnapshot.kt`: no change — `Card` is embedded, so `imageUrl` rides to the watch automatically (we simply won't render it there).

**(c) iOS SwiftUI**
- `Views/CardScreen.swift` (`CardSummary`): `AsyncImage(url: URL(string: card.imageUrl ?? ""))` for the artwork; add an avatar view that reads a locally-stored `UIImage` (empty placeholder until M6).
- `Shared/CardModel.swift`: expose `artworkURL` and an `avatar: UIImage?` sourced from a local per-account store (reuse the `KeychainSecureStore.swift` pattern or the app container, keyed by account id).

**(d) Watch impact** — none. Keep artwork/avatar off `WatchCardScreen.swift`; the wrist shows only the code.

**(e) Verify (Simulator)** — sign in, artwork renders via `AsyncImage` (network only, no entitlement). Avatar slot stays empty until a local photo exists. `./gradlew :shared:jvmTest` covers the DTO/field mapping.

---

## M3 — Card fields we already fetch but don't show

Cheapest content wins: several fields are already on the wire (some already parsed) and simply not surfaced.

**(a) Endpoint / fields** — same `GetUserCardDetails`. Already-parsed-but-unused: `ActivationDate: DateTime?`, `DeactivationDate: DateTime?`. Not-yet-fetched, low cost: `LoyaltyProgramEnabled: bool`, `CardTypeCode: string`, `IsVirtualOnly: bool`, `ClientStatus: string`. (`CardProductName` is already shown as `planName`.)

> **Correctness fix to fold in:** the real `CardStatus` enum is **only** `Active=1 / Inactive=2`, serialized by a converter that emits **either** the string name **or** a bare number. The clone types `cardStatus: String?` and matches uppercased strings, and its `SUSPENDED/BLOCKED/ONHOLD/EXPIRED/DEACTIVATED` branches are dead. If the wire value is numeric, string deserialization throws. Verify against a real capture; if numeric, add lenient/custom parsing and collapse the mapping to Active→`ACTIVE`, Inactive→`EXPIRED`.

**(b) Kotlin core**
- `MultisportDtos.kt` → `GetUserCardDetailsDto`: add `loyaltyProgramEnabled: Boolean? = null`, `cardTypeCode: String? = null`, `isVirtualOnly: Boolean? = null`, `clientStatus: String? = null`. (`activationDate`/`deactivationDate` already present.)
- `model/Card.kt` → `Card`: add `activatedAtMillis: Long? = null`, `loyaltyEnabled: Boolean? = null`, `productCode: String? = null`, `isVirtualOnly: Boolean? = null`; populate the existing `validUntilMillis` from `deactivationDate`.
- `MultisportProvider.kt` → `loadCard()`: parse `activationDate`/`deactivationDate` to epoch millis via `Iso8601`; set the new fields; harden the `cardStatus` mapping per the note above.
- `model/CardSnapshot.kt`: no change (rides in `Card`).

**(c) iOS SwiftUI**
- `Views/CardScreen.swift` (`CardSummary` / `StatusFooter`): add rows — "Member since" (`activatedAtMillis`), "Valid until" (`validUntilMillis`), product code, a small loyalty badge, a "Virtual only" tag. Stock `LabeledContent`/`Label`, `.secondary` styling.

**(d) Watch impact** — flows through the snapshot automatically; keep the watch lean (optionally a one-line "member since"). No new payload keys.

**(e) Verify (Simulator)** — sign in, confirm the rows render. `./gradlew :shared:jvmTest` for the date-parse + status-mapping unit tests (fast, no simulator).

---

## M4 — Photo-verification "pending validation" banner (read-only)

Show the same infobox the official app shows, driven purely by a read-only status poll. No photo change here.

**(a) Endpoint / fields**
- `GET /api/v1/{c}/{l}/Card/GetUserPhotoVerificationStatus?PhoneInstallationId={guid}` (v1, bearer). Response: `{ "userPhotoId": int, "status": UserPhotoVerificationStatus? }` — camelCase, and the status arrives as its name (`"Unverified"`), confirmed by capture.
- `UserPhotoVerificationStatus`: `Unverified=0, Verified=1, Rejected=2, Reverification=3` (accepts string name **or** int; null allowed).
- `PhoneInstallationId` = `currentVAPhoneInstallationId` (already fetched in card details).

**(b) Kotlin core**
- `MultisportDtos.kt`: add `GetUserPhotoVerificationStatusDto(val status: String? = null)`.
- `model/Card.kt`: add `enum class PhotoVerificationStatus { UNVERIFIED, VERIFIED, REJECTED, REVERIFICATION, UNKNOWN }`.
- `provider/multisport/MultisportEndpoints.kt`: add `fun photoVerificationStatusPath(installationId: String) = "/api/v1/$country/$lang/Card/GetUserPhotoVerificationStatus?PhoneInstallationId=$installationId"`.
- `provider/SportsProvider.kt`: add `suspend fun loadPhotoVerificationStatus(session: Session): PhotoVerificationStatus? = null` (default null so `DemoProvider` needs nothing); add `photoVerification: Boolean` to `ProviderCapabilities`.
- `MultisportProvider.kt`: implement — GET with the cached `currentVAPhoneInstallationId`, map the enum (tolerate name or int); set `capabilities.photoVerification = true`.
- `model/CardSnapshot.kt`: add `photoVerificationStatus: PhotoVerificationStatus? = null` so the banner is cacheable/offline-renderable; thread it in `OpenMultisportClient.buildSnapshot`.
- `OpenMultisportClient.kt`: fetch the status during `refreshSnapshot` (best-effort, same pattern as usage/visits) and fold it into the snapshot.

**(c) iOS SwiftUI**
- `Views/CardScreen.swift`: an infobox above the card — `UNVERIFIED`/`REVERIFICATION` → "Photo pending validation"; `REJECTED` → "Identity check rejected"; `VERIFIED`/`UNKNOWN` → nothing. Stock `Label` in a tinted rounded rectangle, orange/red semantic color.
- `Shared/CardModel.swift`: expose `photoStatus`.

**(d) Watch impact** — none (phone-only card UI). Even though it's in the snapshot, `WatchCardScreen.swift` ignores it.

**(e) Verify (Simulator)** — read-only and repeatable against the real account; sign in, confirm the banner tracks the returned status. `:shared:jvmTest` for enum name/int mapping. No device, no paid account.

---

## M5 — Notifications: list + unseen count + consent toggles

Net-new subsystem (nothing exists today). **Push vs REST — read this first:** all five endpoints are ordinary **bearer-authenticated REST** and are fully exercisable in the iOS Simulator with just a signed-in token. **Actual remote push delivery** is the *only* piece that needs the Push Notifications entitlement + a **paid Apple Developer account** + APNs, and **remote APNs does not work in the Simulator** — but list / count / mark-read / consents never touch it. The `deviceToken` in the consent call is an APNs token; when there is none, send the official app's literal placeholder `"*******"`.

**(a) Endpoints (all v2, POST, bearer)**
- `Notification/GetPushNotificationList` — body `{ noOfDays: 30 }` → **bare array** `List<NotificationDto>`. *(read-only)*
- `Notification/GetUnseenNotificationCount?lookbackDays=30` — empty body → `{ count: int }`. *(read-only)*
- `Notification/UpdatePushNotificationStatus` — body `{ pushNotificationId: [int,…], status: "Read" }` → empty (2xx = success). **⚠ writes: marks read on the real account.**
- `Notification/UpsertUserNotificationConsents` — body `{ endUserAccountId, deviceToken, marketingConsent, systemConsent, mobileAppLanguage }` → `{ status }`. **⚠ writes real consent flags + registers a push token.**
- `Notification/ClearPushNotificationToken` — body `{ endUserAccountId }` → `{ status }`. **⚠ detaches the device's push registration.**

**Fields.** `NotificationDto`: `pushNotificationId:int, title, content, link, campaignLabel, scheduledDate, icon, status`. `NotificationIcon` (string): `Benefit=1, Discount=2, Pin=3, Card=4, Star=5`. `NotificationStatus` (string): `Unseen=0, Seen=1, Read=2` (client only ever sends `Read`). `endUserAccountId` = `euzAccountId` from card details.

**(b) Kotlin core**
- **Close the DTO gap first** — `MultisportDtos.kt` → `GetUserCardDetailsDto`: add `euzAccountId: Int? = null`, `deviceToken: String? = null`, `notificationMarketingConsent: Boolean? = null`, `notificationSystemConsent: Boolean? = null`. (`euzAccountId` is required as `endUserAccountId`; the two booleans seed the toggles.)
- `MultisportDtos.kt`: add `GetPushNotificationListRequestDto(noOfDays: Int = 30)`, `NotificationDto(...)`, `UnseenNotificationCountResponseDto(count: Int)`, `NotificationStatusUpdateRequestDto(pushNotificationId: List<Int>, status: String)`, `UpsertUserNotificationConsentsRequestDto(endUserAccountId, deviceToken, marketingConsent, systemConsent, mobileAppLanguage)`, `ClearPushNotificationTokenRequestDto(endUserAccountId)`, plus result DTOs carrying a `status: String`.
- New `@Serializable` string enums `NotificationStatus`, `NotificationIcon`; a domain `Notification` model for the UI.
- `MultisportEndpoints.kt`: add v2 builders — `pushNotificationListPath()`, `unseenCountPath(lookbackDays)`, `updateNotificationStatusPath()`, `upsertConsentsPath()`, `clearPushTokenPath()`, all `"/api/v2/$country/$lang/Notification/…"`. The list is a bare array → `postJson<Req, List<NotificationDto>>`.
- **Provider surface:** add a capability-gated optional interface `NotificationsProvider` (`loadNotifications()`, `unseenCount()`, `markRead(ids)`, `getConsents()/setConsents(marketing, system)`, `clearPushToken()`), implemented by `MultisportProvider`, unimplemented by `DemoProvider`; add `notifications: Boolean` to `ProviderCapabilities`.
- `OpenMultisportClient.kt`: thin `Outcome`-returning wrappers reusing `validSession()` for auth/reauth.

**(c) iOS SwiftUI**
- New `Views/NotificationsScreen.swift` — a `List` of rows (SF Symbol per `NotificationIcon`, title, content, date "Today" else `dd.MM.yyyy`, optional "Check details" opening `link` externally). Empty → `ContentUnavailableView`. Pull-to-refresh. Mark-as-read on scroll: queue unread ids, de-dupe, debounce ~300 ms, flush one `markRead(ids)` batch with `"Read"`.
- Present from `CardScreen.swift` via a bell toolbar item, **or** add a fourth `TabView` tab in `RootView.swift` (`Label("Alerts", systemImage: "bell")`).
- Unseen badge: `CardModel.swift` exposes `unseenCount` / `hasUnread`; badge the bell or tab.
- Consent toggles in `Views/SettingsScreen.swift`: a `Section("Notifications")` with two `Toggle`s (Marketing, System) seeded from the card-details consent booleans, flipping → `setConsents(...)` then re-fetch card data — parallel to the existing Provider / Apple Watch / Sign-out sections. Show a "notifications disabled" hint if OS permission is off.

**(d) Watch impact** — none. Phone-only; keep it out of `SnapshotCodec`/`WatchSync` and off `OpenMultisportWatch`.

**(e) Verify (Simulator)** — List / unseen / mark-read / consents are pure REST, fully exercisable with a signed-in token, no APNs / entitlement / paid account. **Keep it read-only against the real account:** `GetPushNotificationList` and `GetUnseenNotificationCount` only. `UpdatePushNotificationStatus` marks real notifications read, and `UpsertUserNotificationConsents` writes real consent — assert the request body (or point at a mock/staging) rather than firing with real values. Do **not** expect a remote push banner in the Simulator. `:shared:jvmTest` validates the DTO shapes fast.

---

## M6 — Photo upload  ⚠️ RISKY — CHANGES THE USER'S REAL PHOTO

> **Warning.** The image bytes are **never uploaded** — but `SubmitPhotoChange` **burns a finite server-side photo-change quota** (`LimitExceeded` is a real counter) and **flips the account's verification state to Unverified, queuing a human re-verification of the real card.** Do not call it casually against a live account. Everything except step 4 below is read-only or local.

**(a) Endpoints**
- `GET /api/v1/{c}/{l}/Register/CheckIfPhotoChangeLimitHasBeenExceeded` → `{ Status }` enum `OK=1, LimitExceeded=2, TemporaryProblemTryAgainLater=999`. *(read-only; treat "does calling it consume a slot?" as unconfirmed.)*
- `POST /api/v1/{c}/{l}/Register/SubmitPhotoChange` — body `{ PhoneInstallationId: Guid }` (the **only** field) → `{ Status }` enum `OK=1, LimitExceeded=2, InvalidRequest=3, TemporaryProblemTryAgainLater=999`. **⚠ account-mutating.**

**(b) Kotlin core**
- `MultisportDtos.kt`: `CheckPhotoChangeLimitDto(status: String? = null)`, `SubmitPhotoChangeRequestDto(phoneInstallationId: String)`, `SubmitPhotoChangeResponseDto(status: String? = null)`.
- `model/Card.kt`: small result types for the limit/submit statuses.
- `MultisportEndpoints.kt`: `checkPhotoChangeLimitPath()` → `Register/CheckIfPhotoChangeLimitHasBeenExceeded`; `submitPhotoChangePath()` → `Register/SubmitPhotoChange`.
- `MultisportProvider.kt` (+ `SportsProvider` optional methods): `checkPhotoChangeLimit(session)`, `submitPhotoChange(session)` using the cached `currentVAPhoneInstallationId`; gate behind a `photoManagement` capability flag.
- **Local avatar bytes** are a device-only feature (mirror the official `UserPhotoStorage`): a per-account local store with a tamper check keyed to the account id. No server field, no sync, **not** in the snapshot.

**(c) iOS SwiftUI**
- New views mirroring `ChoosePhoto / AdjustPhoto / PhotoPreview`: a confirmation sheet ("your card will need re-verification"), `PhotosPicker` (gallery), a crop/rotate view, and a preview that runs **on-device face validation via Vision** (`VNDetectFaceLandmarksRequest`) — the analogue of `PhotoValidationService` (cosmetic gating only).
- On `Submit → OK`: replicate `MakeTempUserPhotoFinalAndMarkAsUnverified` — promote the local temp photo to final, set the **local** status to Unverified, and drive the M4 infobox.
- `Shared/CardModel.swift`: avatar `UIImage`, change-photo actions, `photoStatus`.

**(d) Watch impact** — none. Avatar and verification are phone-only; keep the avatar off the watch (privacy + payload size).

**(e) Verify (Simulator)** — endpoints 1 & 2 (status/limit) are safe to branch the UI on. `PhotosPicker` works (sample photos / drag-drop); **camera capture is unavailable in the Simulator** — exercise the gallery branch only. Vision runs in the Simulator. **Do not fire `SubmitPhotoChange` against a real account in a routine test** — stub the happy path and set the local status to Unverified to drive the banner. No paid account / push needed.

---

## M7 — SMS / virtual-access / device-switch  ⚠️⚠️ DANGER — CAN BREAK REAL CHECK-IN

> **Do not wire this into the user's primary MultiSport account.** The clone works precisely because it **reuses the official app's `currentVAPhoneInstallationId`**, so both apps generate identical, both-valid codes side by side. `AssignVirtualAccess(PhoneInstallationId = <clone's GUID>)` **rebinds the account's virtual-access device to the clone**, which:
> 1. **immediately stops the user's official app from producing scannable codes**,
> 2. **disables the plastic card** on the "switch" path,
> 3. **burns a finite device-assignment slot** (recovery = redo the SMS flow on the real phone), and
> 4. **kills the watch** (it still holds the old GUID) until re-synced.
>
> **Recommendation: do NOT implement device-switch on the user's primary account.** If ever needed (a fresh account never touched by the official app), do it **only against a throwaway test account.** The clone intentionally implements none of this today.

**(a) Endpoints (all v1, POST, bearer)**
- `Register/CheckMatchingLastDeviceRegistration` — `{ PhoneInstallationId?, PhoneBrand, PhoneModel, PhoneName, OsVersion }` → `{ HasActiveRegistrations, IsMatching }`. *(read-only)*
- `Register/GetCurrentPhoneInstallationForUser` — `{}` → `{ InstallationId }`. *(read-only)*
- `Register/IsSmsCodeViaEmailAllowed` — `{}` → `{ Allowed }`. *(read-only)*
- `Register/GetSmsVerificationCode` — `{ PhoneNumber, PrivacyPolicyAgreementAccepted?, MarketingContentAgreementAccepted?, PhoneName, OsVersionNumber, PhoneBrand, PhoneModel }` → `{ Status }` (`OK=1, DeviceAssignmentLimitExceeded=2, InvalidPhoneNumber=3, TemporaryProblemTryAgainLater=4, UserSmsLimitExceeded=5`). **⚠ sends a real SMS, rate-limited.**
- `Register/SendSmsViaEmail` — `{}` → `{ Status }` (`OK=1, TemporaryProblems=2`). **⚠ sends a real email.**
- `Register/ConfirmSmsVerificationCode` — `{ PhoneNumber, VerificationCode:int(4), PhoneInstallationId:Guid, ProceedWhenPhoneNumberAssignedToDifferentAccount:bool, PhoneName, OsVersionNumber, PhoneBrand, PhoneModel }` → `{ Status }` (incl. `PhoneNumberAssignedToDifferentAccount=6`). **⚠ account-mutating; burns a device-assignment slot.**
- `Card/AssignVirtualAccess` — `{ PhoneInstallationId: Guid }` → `{ Status }` (`OK=1, InvalidParameters=2, InstallationNotActive=3, TemporaryProblemTryAgainLater=999`). **⚠⚠ the switch that breaks real check-in.**

**(b) Kotlin core (only if ever built, and only for a test account)** — `MultisportEndpoints.kt`: `smsRequestPath`, `smsConfirmPath`, `assignVirtualAccessPath`, `checkMatchingRegistrationPath`, etc.; DTOs mirroring the shapes above; provider methods `requestSmsCode()/confirmSmsCode()/assignVirtualAccess()`; generate + persist the clone's **own** install GUID (the `AppInstallationInfo` analog — reuse `SignInRequest.deviceId`). **Not wired today.**

**(c) iOS SwiftUI** — a phone→SMS→code flow; `SettingsScreen.swift` is the natural home. Explicitly **not** built.

**(d) Watch impact** — downstream only: if the GUID the watch holds stops being the account's registered one, its codes silently stop scanning.

**(e) Verify (Simulator)** — #3/#4/#6 are read-only and safe. #5/#7 send a real SMS/email. **#8/#1 mutate and can break the real check-in — never exercise against the user's account, Simulator or not.** None of the eight needs a paid account or push infra.

---

## Branding & rename

The `.xcodeproj` is **generated by `./scripts/gen-xcode.sh` from `iosApp/project.yml`** and is not committed — so every branding change must live in `project.yml` / the asset catalogs, **never** set through the Xcode UI (it would be overwritten on the next regen).

### Display name → "OpenMultisport"

`iosApp/project.yml`, change `CFBundleDisplayName` in **both** targets:

```yaml
targets:
  OpenMultisport:
    info:
      properties:
        CFBundleDisplayName: OpenMultisport   # was: MultiSport
  OpenMultisportWatch:
    info:
      properties:
        CFBundleDisplayName: OpenMultisport   # was: MultiSport
```

Also the one hardcoded UI string: `iosApp/OpenMultisport/Views/RootView.swift` → `SignInScreen`'s `.navigationTitle("MultiSport")` → `.navigationTitle("OpenMultisport")`.

**Leave alone** (these are the *backend/provider* identity, legitimately "MultiSport"): `ProviderChoice.multisport.displayName = "MultiSport"` (`CoreEnvironment.swift`) and `MultisportProvider.displayName = "MultiSport"` (`MultisportProvider.kt`). Bundle ids already carry the OpenMultisport identity.

### Accent color → a MultiSport blue that reads in light and dark

Current value (both catalogs, single "universal" color): sRGB `red 0.078, green 0.325, blue 0.478` ≈ `#14537A` — a dark, muted navy that disappears on a dark background. Replace with a brighter brand blue and add a dark-appearance override so the tint stays legible both ways. Edit **both** files identically:

- `iosApp/OpenMultisport/Assets.xcassets/AccentColor.colorset/Contents.json`
- `iosApp/OpenMultisportWatch/Assets.xcassets/AccentColor.colorset/Contents.json`

```json
{
  "colors" : [
    {
      "idiom" : "universal",
      "color" : {
        "color-space" : "srgb",
        "components" : { "red" : "0.000", "green" : "0.451", "blue" : "0.729", "alpha" : "1.000" }
      }
    },
    {
      "idiom" : "universal",
      "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ],
      "color" : {
        "color-space" : "srgb",
        "components" : { "red" : "0.235", "green" : "0.596", "blue" : "0.855", "alpha" : "1.000" }
      }
    }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
```

- Light / default: `#0073BA` (0.000, 0.451, 0.729) — reads on white, unmistakably MultiSport blue.
- Dark: `#3C98DA` (0.235, 0.596, 0.855) — brighter so it holds up on a black background.

Wired via `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor` (already set in both targets). This is the single global tint lever — it recolors the selected tab item, all `Button`s/`ProgressView`s, the Settings `Picker`, form tint, and the watch's button/countdown accents **without touching any view code**. The QR stays black-on-white (`CheckInCodeView` forces a white background) — correct, scanners need max contrast.

---

## Later — Discovery ("nice to show")

All discovery endpoints are **unauthenticated and read-only** (no `Session` needed — a real simplification) and none feeds the check-in code or the watch. Build order by ROI:

1. **`GET /Metadata`** (unversioned, locale-free) → `{ CountryData[], QrCodeRefreshTime }`; each `CountryDataResponse` has `CustomerCarePhoneNumber, BenefitContactEmail, MobileFaqUrl, MobileTermsOfUseUrl, MobilePrivacyPolicyUrl, RegisterUrl, MultisportUrl`. **Highest ROI** — tiny payload, drives a real Help section folded into `SettingsScreen.swift`.
2. **`GET Home/GetInitialData`** → `Cards, Amenities, ActivityModel{Activities, TrendingActivities}, ActivitiesGroup, DiscountCategories, EnableDiscountsPerCountry`. The catalog behind a Discover tab.
3. **`Facility/list` (POST) + `Facility/{id}` (v2 GET)** — "find a gym near me"; heaviest lift (needs location + a detail screen).
4. **`Facility/cluster` (POST)** — only pays off with a map.
5. **`Facility/search/*` / `Facility/objectsearch/*`** — typeahead; only alongside a facility feature.
6. **`Facility/popular` (v2 GET)** — suggestion chips; cosmetic.

**Skip (dead in the official app, no callers):** `getHotjarSurveyLink`, `Location/preffered`, `Facility/numberOfPlaces`.

**Shape of the work:** new `provider/multisport/DiscoveryDtos.kt`; add path builders to `MultisportEndpoints.kt` (`metadataPath = "/Metadata"`, `initialDataPath()`, `facilityListPath()`, `facilityDetailsPath(id)` on the v2 tree, `facilityClusterPath()`, `facilitySearchPath(text)`, `popularPath()`); implement on `MultisportProvider` (or a sibling `DiscoveryProvider`) reusing `ApiClient` with **no `Session`**; clean core models (`SupportInfo`, `Activity`, `FacilityCard`, `FacilityDetail`); `DemoProvider` returns canned data; add `ProviderCapabilities` flags (`facilityDirectory`, `discover`). iOS: a `Views/DiscoverScreen.swift` tab (`Label("Discover", systemImage: "map")`) + `FacilityList`/`FacilityDetail`, support links in `SettingsScreen.swift`. **Watch unaffected.**

**Verify:** anonymous `curl 'https://api-mobile.bsinternational.pl/Metadata'` and `.../api/v1/cz/cs/Home/GetInitialData`; `:shared:jvmTest` against the new provider methods + `DemoProvider`; in-Simulator, open the Discover tab without signing in and use **Features ▸ Location ▸ Custom Location** to check distance sorting.

---

## Simulator run loop

1. **Toolchain:** JDK 21+ (JDK 26 works — the Gradle wrapper was bumped to 9.7.1 for it). Xcode with an iOS 17 simulator; a free/personal Apple team is enough (the watch runs off the synced `CardSnapshot`, not a shared-keychain entitlement).
2. **Generate the project:** `./scripts/gen-xcode.sh` — builds the shared XCFramework and regenerates `OpenMultisport.xcodeproj` from `project.yml`. Re-run after any `project.yml` / asset / Kotlin change.
3. **Run:** open `OpenMultisport.xcodeproj`, select the **OpenMultisport** scheme + a simulator (e.g. iPhone 15). In `SettingsScreen`, switch **Backend → MultiSport** — it applies live (`CardModel.replaceClient`), no relaunch needed.
4. **Sign in** on `SignInScreen` with **real MultiSport credentials** (password grant works from the Simulator; renders only if that account already has virtual access provisioned by the official app).
5. **What to look for:** card artwork (M2), the new card fields (M3), the verification banner (M4), the Notifications list + bell badge and consent toggles (M5). Toggle Airplane Mode to confirm the QR still renders offline. Run a paired watchOS simulator + Settings → "Sync now" to confirm `WatchCardScreen` renders the same code from the pushed snapshot.
6. **Fast core validation without a simulator:** `./gradlew :shared:jvmTest` exercises DTO/enum mapping, date parsing, endpoint path builders, and the existing `VisitCode` fixtures — the quickest signal that a core change is sound before rebuilding the app.

**Needs a real device / paid Apple account (out of scope for these milestones):** camera capture (M6 gallery path works in-sim), and **remote push delivery** for M5 (the entitlement + paid account + APNs) — every M5 REST call itself works in the Simulator with a plain bearer token.
