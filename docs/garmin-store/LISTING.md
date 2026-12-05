# Connect IQ Store listing - Fitnesska (watch app)

Paste-ready for <https://apps.garmin.com/developer/> → Upload an App. The
checklist itself is [../GARMIN-STORE.md](../GARMIN-STORE.md); this is the
copy. The package is `garminApp/bin/OpenMultisport.iq` from
`garminApp/build.sh --package`. The icon is the phone app's 1024 icon. The
hero is not generated yet: the 1.3 betas' `scripts/store-cover.py` drew one
(on `release/1.3`), and porting it onto the rebrand's cover script is open.

## App name

Fitnesska

## Category

Utilities

## Description (English)

Your MultiSport card's check-in code on your Garmin - no phone in range
needed.

Sign in once in the Fitnesska app on your phone, and your Garmin shows the
same code as the phone: raise your wrist at the turnstile and the code is
already there, drawn large on a white panel and refreshed every few
seconds. Below it, a scroll or a tap away, the card as reception sees it -
your photo, your name, your number, the plan, and how many visits are left
this period. Tap the photo and it fills the screen.

The code is drawn on the watch from its own clock, so it works without the
phone or the internet. Every watch you use gets the card from the phone and
shows it at the same time. Sign out on the phone and the watch clears the
card the next time the two meet.

What it needs: the Fitnesska app on an iPhone or Android phone, signed in to
your MultiSport account, and Garmin Connect on the phone - the watch talks
to the phone through it. Permission used: Communications, for exactly that.

Fitnesska is an independent companion app, not affiliated with or endorsed
by the operators of the card service it connects to. The watch sends
nothing anywhere except to your own phone.

## Description (Czech)

Kód pro vstup z vaší karty MultiSport na hodinkách Garmin - telefon v
dosahu není potřeba.

Přihlaste se jednou v aplikaci Fitnesska v telefonu a hodinky Garmin
ukazují stejný kód jako telefon: u turniketu zvednete zápěstí a kód už tam
je, velký na bílém panelu, obnovovaný každých pár sekund. Pod ním, na jedno
posunutí nebo ťuknutí, karta tak, jak ji vidí recepce - vaše fotka, jméno,
číslo, tarif a kolik vstupů v tomto období zbývá. Ťukněte na fotku a
vyplní celou obrazovku.

Kód se kreslí v hodinkách podle jejich vlastních hodin, takže funguje bez
telefonu i bez internetu. Každé hodinky, které používáte, dostanou kartu z
telefonu a ukazují ji současně. Když se v telefonu odhlásíte, hodinky kartu
smažou, jakmile se s telefonem příště spojí.

Co je potřeba: aplikace Fitnesska na iPhonu nebo telefonu s Androidem,
přihlášená k vašemu účtu MultiSport, a Garmin Connect v telefonu - hodinky
s telefonem mluví skrz něj. Použité oprávnění: Communications, právě na to.

Fitnesska je nezávislá doplňková aplikace, bez vazby na provozovatele
služby karet a bez jejich podpory. Hodinky nic neposílají nikam jinam než
do vašeho telefonu.

## What's new (first upload)

First release: the card on your Garmin, the same code as on your phone;
the photo fills the screen on a tap; English, Czech, Slovak, Bulgarian,
Croatian and Turkish.

## Links

- Support: https://vvlasy.github.io/open-multisport/support
- Privacy policy: https://vvlasy.cz/en/fitnesska/privacy (must stay at
  this address, or redirect from it: the developer agreement requires it)
- Source: https://github.com/vvlasy/open-multisport
- Companion apps: the App Store and Google Play listings of Fitnesska.

## Assets

- Icon 1024x1024, square, opaque:
  `iosApp/OpenMultisport/Assets.xcassets/AppIcon.appiconset/icon-1024.png`.
- Hero 1800x1000: to be made (see above).
- Screenshots: one per screen shape in the product list, PNG at the native
  resolution, no bezel. From the simulator's File → Save Screenshot with
  the card loaded, for a round 260 (fenix 7), 280 (fenix 7X), 416 (epix 2)
  and 454 (venu 3) product.

## Product list

`garminApp/manifest.xml` lists the fenix 7 and 8 families, epix, the
Forerunner 165, 255, 265, 955 and 965, Venu 2 and 3 and vivoactive 5. Only
the epix 2 has been run on a real watch; the code's panel is sized from
the display at draw time, so the others should fit, but the checklist's
warning stands - trim the list to what has been seen if in doubt.
