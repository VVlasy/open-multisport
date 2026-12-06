# Fitnesska — Privacy Policy

_Last updated: 6 December 2026_

Fitnesska is an independent app for keeping your gym cards and showing their
check-in codes on your phone and your watch: iPhone and Apple Watch, Android
and Wear OS, and Garmin watches through the Fitnesska Connect IQ app. This
policy explains what the app does and does not do with your information, and
it applies to all of these apps alike. Until version 1.3 the app was called
OpenMultisport; nothing about its data handling changed with the name.

## Who is responsible
Fitnesska is made and published by **Victor Vlasák**, a sole trader registered
in the Czech Republic, IČO 08995923 ("the developer", "I"). For any question
about this policy or your data, write to **vvlasy@gmail.com**.

This is the developer's privacy policy, not Garmin's, Apple's or Google's.
Anything you enter into Fitnesska is entered into Fitnesska, not into those
companies' services.

## In short
- Fitnesska has **no server of its own**. The developer receives no data from
  the app.
- Your data stays on **your own phone and your own watch**, and goes only to
  **the membership service you sign in to**.
- **No analytics, no advertising, no tracking.**
- **Your location, if you allow it, is used on your phone only** - to show
  where you are on the map of places your cards get you into. It is not
  stored by the developer and not sent to any membership service.
- On Garmin watches the app reads **no health, activity, fitness, location or
  sensor data**, and does not use your Garmin Connect account data.

## What the app stores, and where
- **Cards you add yourself** - a name, the code and an optional note - are
  stored on your phone only, in the same secure store as below. They are
  never sent anywhere, not to the developer and not to any provider.
- **Your membership sign-in (username and password) and session** are stored
  on your phone in the **iOS Keychain**, or on Android encrypted with a key
  held in the **Android Keystore**. They are used only to sign in to the
  membership service.
- **Your membership card details** - card number, plan, card holder's name,
  status, visits left - **and your photo**, as returned by that service, and
  an avatar you choose, are cached on your phone.
- **A per-installation device identifier** is generated on your phone, because
  the membership service requires one to register the device. It identifies
  the app installation to that service and is used for nothing else.

## Watches
If you have a watch with the Fitnesska watch app, the phone sends it a copy of
your membership card after you sign in: the card details, your photo and the
device identifier, from which the watch draws the check-in code. Every such
watch gets the same copy and shows the same code as the phone. Your username,
password and session never leave the phone.

- **Apple Watch** - sent over Apple's encrypted WatchConnectivity link.
- **Wear OS** - sent over the Wear OS Data Layer provided by Google Play
  services.
- **Garmin** - see the next section.

## Garmin watches
The Fitnesska watch app for Garmin is a Connect IQ app. It talks to the
Fitnesska phone app through the **Garmin Connect** app on your phone, using
Garmin's Connect IQ messaging.

**What the Garmin app uses.** It asks for one Connect IQ permission:
**Communications**, to exchange messages with the phone app. It does not ask
for, read or store your heart rate, activities, sleep, steps, position, user
profile, sensors or any other data from the watch or from your Garmin Connect
account. It does not use the Garmin Connect Developer Program (Health,
Activity or other cloud) APIs.

**What is stored on the Garmin watch**, in the app's own storage, once the
phone has sent the card:
- card number, plan, card holder's name, status and visits left;
- your photo and the card's picture, so the staff at the desk can compare the
  photo with your face;
- the device identifier that the membership service registered to you, from
  which the watch draws the check-in code;
- a random identifier for this watch app installation, the app's language,
  and when the phone last sent an update.

The watch does **not** store your username, password or any access token, and
makes no requests to the membership service or anywhere else.

**Where it goes.** A Garmin watch has no internet connection of its own, and
the Fitnesska watch app uses none. Every message between the watch and the
Fitnesska phone app passes through the Garmin Connect app on your phone.
The data the watch app handles is the developer's responsibility, not
Garmin's: Garmin only carries the messages between watch and phone, and the
app gives Garmin nothing for Garmin's own use. The developer receives none of
it either; it stays on your phone and your watch. Garmin's handling of data
that passes through Garmin Connect is covered by
[Garmin's privacy policy](https://www.garmin.com/privacy/).

**How it is removed.** Signing out on the phone deletes everything the app
stored on the watch. If the card is activated on another device, the phone
tells the watch to delete the device identifier, so it stops showing a code.
A watch that is out of reach, or whose app is closed, gets either message the
next time it connects to the phone. Removing the Fitnesska app from the watch
in Garmin Connect or the Connect IQ Store deletes all of its storage.

## Where your information goes
- To **the membership service you sign in to**, to sign in and fetch your
  card. That service's own privacy policy covers what it does with it.
- Between **your own phone and your own watch**, over the links named above.
- To **the map service**, when you open a map of places: Apple Maps on
  iPhone, OpenFreeMap (OpenStreetMap data) on Android. As with any map, it
  receives the area you are looking at so it can draw it - not your name,
  your cards or your sign-in. The list of places comes from the membership
  services' public lists, without your sign-in. Where a service gives a gym's
  address without a map position, the phone's own geocoding service (Apple's
  or Google's) is asked for that gym's position; the address is the gym's,
  not yours.
- **Nowhere else.** The app contains no analytics, advertising, crash
  reporting, or third-party trackers or SDKs, other than the platforms' own
  watch links (Apple WatchConnectivity, Google's Wear OS Data Layer, Garmin's
  Connect IQ SDK) and, on Android, the open-source MapLibre map engine. Nothing is sold, rented or shared.

## What the developer receives
- **Nothing from the app.** The developer operates no server and collects no
  data through the apps.
- **Support emails.** If you write to me, I receive what you choose to write
  and your email address. I use them only to answer you, and delete the
  conversation when it is no longer needed, at the latest two years after the
  last message, unless the law requires keeping it longer.

## How long data is kept
Data in the app is kept on your devices for as long as you use it and is
removed as described below. The developer keeps no copy, so there is nothing
to keep anywhere else.

## Your control
- **Signing out** removes the session, sign-in, cached membership card and
  photo from the phone, and tells your watch to clear its copy. Cards you
  added yourself stay until you remove them.
- **Deleting the app** removes its data from the device; on Android, clearing
  the app's storage does the same. Removing the watch app from a watch removes
  the watch's copy.

## Your rights
Under the EU General Data Protection Regulation (GDPR) you have the right to
access, correct and delete personal data about you, to restrict or object to
its processing, and to data portability. Because the app keeps your data only
on your own devices, you exercise most of these rights directly in the app as
described above. For anything the developer holds (support emails), write to
**vvlasy@gmail.com** and I will answer within one month.

Personal data in support emails is processed to answer your request (GDPR
Art. 6(1)(b) and (f)). You can also lodge a complaint with the Czech data
protection authority, the Úřad pro ochranu osobních údajů
([uoou.gov.cz](https://uoou.gov.cz)), or the authority where you live.

## Security
Sign-in data on the phone is kept in the platform's encrypted store (iOS
Keychain, Android Keystore). Data moves between phone and watch only over the
platforms' own watch links. All connections to the membership service use
HTTPS.

## Children
The app is not directed at children and collects no personal information beyond
what a membership account holder enters to sign in.

## Changes
If the way the app handles data changes, this page is updated before the
change ships, and the date at the top changes. The address of this page stays
the same.

## Trademarks
Fitnesska is not affiliated with, endorsed by or connected to MultiSport or
its operators, Garmin, Apple or Google, or any other card provider. MultiSport
is a trademark of its owner. Garmin, Garmin Connect and Connect IQ are
trademarks of Garmin Ltd. or its subsidiaries.

## Contact
Victor Vlasák, IČO 08995923, Czech Republic - **vvlasy@gmail.com**.
