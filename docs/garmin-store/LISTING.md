# Connect IQ Store listing - Open Multisport (watch app)

Paste-ready for <https://apps.garmin.com/developer/> → Upload an App. The
checklist itself is [../GARMIN-STORE.md](../GARMIN-STORE.md); this is the
copy. The package is `garminApp/bin/OpenMultisport.iq` from
`garminApp/build.sh --package`, the icon and the hero are written by
`python3 scripts/store-cover.py` under `build/store/garmin/`.

## App name

Open Multisport

## Category

Utilities

## Description (English)

Your MultiSport card's check-in code on your Garmin - on its own, no phone
in range.

Hand the card to the watch from the Open Multisport app on your phone,
once, and the watch checks you in from then on: raise your wrist at the
turnstile and the code is already there, drawn large on a white panel and
refreshed every few seconds. Below it, a scroll or a tap away, the card as
reception sees it - your photo, your name, your number, the plan, and how
many visits are left this period. Tap the photo and it fills the screen.

The card lives on one device at a time. On the watch it works for 48 hours
without the phone or the internet; then it needs a moment near your phone
to confirm the card is still yours, which happens on its own whenever the
two meet. Bring the card back to the phone from the phone app whenever
you like.

What it needs: the Open Multisport app on an iPhone or Android phone,
signed in to your MultiSport account, and Garmin Connect on the phone - the
watch talks to the phone through it. Permission used: Communications, for
exactly that.

Open Multisport is an independent companion app, not affiliated with or
endorsed by the operators of the card service it connects to. Nothing
leaves the watch except to your own phone.

## Description (Czech)

Kód pro vstup z vaší karty MultiSport na hodinkách Garmin - samostatně, bez
telefonu v dosahu.

Předejte kartu hodinkám z aplikace Open Multisport v telefonu, jednou, a
hodinky vás od té chvíle odbavují samy: u turniketu zvednete zápěstí a kód
už tam je, velký na bílém panelu, obnovovaný každých pár sekund. Pod ním,
na jedno posunutí nebo ťuknutí, karta tak, jak ji vidí recepce - vaše
fotka, jméno, číslo, tarif a kolik vstupů v tomto období zbývá. Ťukněte na
fotku a vyplní celou obrazovku.

Karta je vždy jen na jednom zařízení. Na hodinkách funguje 48 hodin bez
telefonu i bez internetu; pak potřebuje chvilku poblíž telefonu, aby se
potvrdilo, že je stále vaše - což se stane samo, kdykoli se potkají. Kartu
vrátíte do telefonu z aplikace v telefonu, kdykoli chcete.

Co je potřeba: aplikace Open Multisport na iPhonu nebo telefonu s Androidem,
přihlášená k vašemu účtu MultiSport, a Garmin Connect v telefonu - hodinky
s telefonem mluví skrz něj. Použité oprávnění: Communications, právě na to.

Open Multisport je nezávislá doplňková aplikace, bez vazby na provozovatele
služby karet a bez jejich podpory. Z hodinek nic neodchází jinam než do
vašeho telefonu.

## What's new (first upload)

First release: the card on your Garmin, on its own for 48 hours between
confirmations; the photo fills the screen on a tap; English, Czech, Slovak,
Bulgarian, Croatian and Turkish.

## Links

- Support: https://vvlasy.github.io/open-multisport/support
- Privacy policy: https://vvlasy.github.io/open-multisport/privacy
- Source: https://github.com/vvlasy/open-multisport
- Companion apps: the App Store and Google Play listings of Open Multisport.

## Assets

- Icon 1024x1024, square, opaque: `build/store/garmin/icon-1024.png`.
- Hero 1800x1000: `build/store/garmin/hero-en.png` (one per language under
  the same folder).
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
