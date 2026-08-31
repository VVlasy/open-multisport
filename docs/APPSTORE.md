# Shipping this

## Read this part first

A third-party client for someone else's service is the hard case for App
Review, and it is worth being clear-eyed about it before investing in polish.

**App Review Guideline 5.2.2** ("Third-Party Sites/Services"): if an app uses a
third party's service, it needs that party's permission, and Review can ask to
see it. An unofficial MultiSport client submitted under your own developer
account has a realistic chance of rejection under this guideline alone.

**Trademarks (5.2.1, 4.1).** "MultiSport" and the Benefit Systems name and logo
are theirs. An App Store listing using that name, or an icon resembling the
card, invites both a rejection and a takedown request. The repository is named
`open-multisport` and the app is generically branded for that reason.

**The provider's own terms.** Whatever your account agreement says about
accessing the service through non-official clients applies regardless of what
Apple thinks.

**Review needs to get past the login.** Guideline 2.1 requires a working demo
account. Handing reviewers real MultiSport credentials is a problem in itself.

None of this affects building and running the app on your own devices, which is
what the project is for today. It affects public distribution.

### Realistic paths

| Path | What it takes | Verdict |
|------|---------------|---------|
| **Personal build** | Apple Developer account ($99/yr), install on your own devices, rebuild yearly | works today, no review |
| **Free provisioning** | no account, but rebuild every 7 days | fine for trying it, painful long-term |
| **TestFlight, internal** | paid account; up to 100 testers you control | usable; still subject to review for external testing |
| **App Store, generic app** | ship with the demo/self-hosted providers only; no MultiSport branding or provider | reviewable on its own merits |
| **App Store, MultiSport client** | written permission from Benefit Systems | the only version that clears 5.2.2 |

The architecture already supports the fourth row: `SportsProvider` is a seam, so
the MultiSport provider can be a module you build locally while a shipped
binary carries only providers you are entitled to distribute. If you do want
the real thing on the store, ask Benefit Systems first - an app that already
works is a much better opening than a proposal.

---

## Checklist for an actual submission

Assuming you have cleared the above.

### Assets and metadata
- [ ] 1024×1024 app icon in `iosApp/OpenMultisport/Assets.xcassets/AppIcon.appiconset`
      (the catalogs are scaffolded but empty - archiving will fail without it)
- [ ] Watch app icon in `iosApp/OpenMultisportWatch/Assets.xcassets`
- [ ] Screenshots: 6.7" and 6.1" iPhone, plus Apple Watch sizes
- [ ] Privacy policy URL (required for any app with a login)
- [ ] Support URL

### Configuration
- [ ] `DEVELOPMENT_TEAM` set - export `OM_DEVELOPMENT_TEAM` or set it in Xcode
- [ ] Bundle IDs registered: `app.openmultisport.ios` and
      `app.openmultisport.ios.watchkitapp` (the watch id must stay a prefix
      extension of the phone id)
- [ ] Version and build number bumped in `iosApp/project.yml`
- [ ] `ITSAppUsesNonExemptEncryption` is already `false` in the generated
      Info.plist - correct, since the app only uses HTTPS, which is exempt

### Privacy
- [ ] App Privacy answers in App Store Connect. As it stands the app collects
      nothing: credentials go to the provider, the token lives in the Keychain,
      no analytics, no third-party SDKs.
- [ ] If you add analytics or crash reporting later, revisit this - and keep
      check-in codes out of any log or crash report.
- [ ] Guideline 5.1.1(v) requires in-app account deletion for apps that create
      accounts. This app signs into an existing account rather than creating
      one; be ready to explain that in review notes.

### Watch specifics
- [ ] The watch app is embedded in the phone app's `Watch` directory (XcodeGen
      does this via the `copy` destination in `project.yml`)
- [ ] `WKCompanionAppBundleIdentifier` matches the phone bundle id
- [ ] Confirm which barcode symbologies actually render on watchOS - see the
      open item in [WATCH.md](WATCH.md)

### Build
```bash
./scripts/gen-xcode.sh release
xcodebuild -project iosApp/OpenMultisport.xcodeproj \
           -scheme OpenMultisport \
           -configuration Release \
           -archivePath build/OpenMultisport.xcarchive archive
```
Then distribute from Xcode's Organizer.

---

## Google Play

Materially easier - Play has no direct equivalent of 5.2.2 - but the trademark
and terms-of-service points still apply. The Wear OS app ships as a separate
APK sharing the phone app's `applicationId`, which is how Play pairs them.
