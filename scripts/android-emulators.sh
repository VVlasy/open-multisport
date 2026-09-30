#!/usr/bin/env bash
# Creates, boots and provisions a phone emulator and a Wear OS emulator with
# the two Android apps, so the port can be tried without a device.
#
#   scripts/android-emulators.sh          # phone and watch
#   scripts/android-emulators.sh phone    # just the phone
#   scripts/android-emulators.sh wear     # just the watch
#
# What it cannot do is pair the two: the Data Layer only connects a watch to
# a phone it is paired with, and pairing two emulators is a job for Android
# Studio's Device Manager ("Pair Wearable"). That assistant needs the phone
# AVD to be a Google Play image with the companion watch app installed from
# Play under a Google account - which is why the phone image below is the
# Play one. The phone app is complete on its own - sign in, or use the demo
# backend from developer settings - and the watch app shows its empty state
# until a phone sends it a card.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
SDKMANAGER="$SDK/cmdline-tools/latest/bin/sdkmanager"
AVDMANAGER="$SDK/cmdline-tools/latest/bin/avdmanager"
EMULATOR="$SDK/emulator/emulator"
ADB="$SDK/platform-tools/adb"

PHONE_IMAGE="system-images;android-36;google_apis_playstore;arm64-v8a"
WEAR_IMAGE="system-images;android-34;android-wear;arm64-v8a"
PHONE_AVD="om_phone"
WEAR_AVD="om_wear"
PHONE_PORT=5554
WEAR_PORT=5556
PACKAGE="app.openmultisport.android"

WHICH="${1:-both}"

# The command-line tools must be a current build: an older sdkmanager writes
# package metadata a newer avdmanager cannot read, and vice versa, and the
# symptom is "Package path is not valid" for an image that is plainly there.
need() { [ -x "$1" ] || { echo "missing: $1 (install the SDK command-line tools, or set ANDROID_HOME)"; exit 1; }; }
need "$SDKMANAGER"; need "$AVDMANAGER"; need "$EMULATOR"; need "$ADB"

ensure_image() {
  # The image itself, not its folder: an interrupted install leaves an empty
  # folder behind, and avdmanager then refuses the package path.
  if [ ! -f "$SDK/system-images/$(echo "$1" | cut -d';' -f2)/$(echo "$1" | cut -d';' -f3)/$(echo "$1" | cut -d';' -f4)/system.img" ]; then
    echo "== installing $1"
    yes 2>/dev/null | "$SDKMANAGER" --install "$1" | grep -vE '^\[=' || true
  fi
}

ensure_avd() { # name image device
  if ! "$AVDMANAGER" list avd -c 2>/dev/null | grep -qx "$1"; then
    echo "== creating AVD $1"
    echo no | "$AVDMANAGER" create avd -n "$1" -k "$2" -d "$3" --force >/dev/null
    # avdmanager writes hw.keyboard=no, which makes the host keyboard useless
    # in the emulator: every field then wants the on-screen keyboard.
    sed -i '' 's/^hw.keyboard=no/hw.keyboard=yes/' "$HOME/.android/avd/$1.avd/config.ini"
    # And it leaves PlayStore.enabled=no even on a Play image; Android Studio's
    # pairing assistant reads that flag to decide whether the phone qualifies.
    case "$2" in *playstore*) sed -i '' 's/^PlayStore.enabled=no/PlayStore.enabled=yes/' "$HOME/.android/avd/$1.avd/config.ini" ;; esac
  fi
}

boot() { # avd port
  local serial="emulator-$2"
  if "$ADB" devices | grep -q "^$serial"; then
    echo "== $1 already running as $serial"
    return
  fi
  echo "== booting $1 as $serial"
  nohup "$EMULATOR" -avd "$1" -port "$2" -no-boot-anim -netdelay none -netspeed full >"/tmp/$1.log" 2>&1 &
  "$ADB" -s "$serial" wait-for-device
  until [ "$("$ADB" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; do sleep 2; done
  echo "   booted"
}

install_and_launch() { # serial apk activity
  echo "== installing on $1"
  "$ADB" -s "$1" install -r -t "$2" >/dev/null
  "$ADB" -s "$1" shell am start -n "$PACKAGE/$3" >/dev/null
}

cd "$ROOT"
echo "== building the debug APKs"
./gradlew :androidApp:assembleDebug :wearApp:assembleDebug --console=plain -q

if [ "$WHICH" = "both" ] || [ "$WHICH" = "phone" ]; then
  ensure_image "$PHONE_IMAGE"
  ensure_avd "$PHONE_AVD" "$PHONE_IMAGE" "pixel_8"
  boot "$PHONE_AVD" "$PHONE_PORT"
  install_and_launch "emulator-$PHONE_PORT" androidApp/build/outputs/apk/debug/androidApp-debug.apk "app.openmultisport.android.MainActivity"
fi

if [ "$WHICH" = "both" ] || [ "$WHICH" = "wear" ]; then
  ensure_image "$WEAR_IMAGE"
  ensure_avd "$WEAR_AVD" "$WEAR_IMAGE" "wearos_small_round"
  boot "$WEAR_AVD" "$WEAR_PORT"
  install_and_launch "emulator-$WEAR_PORT" wearApp/build/outputs/apk/debug/wearApp-debug.apk "app.openmultisport.wear.WearMainActivity"
  # A pairing made in Android Studio survives reboots, but the Data Layer
  # between two emulators rides a port the assistant forwards on the phone
  # while it runs. Without this, both sides report the peer and stay
  # DISCONNECTED; with it, "1 connected" within half a minute.
  if "$ADB" devices | grep -q "^emulator-$PHONE_PORT"; then
    "$ADB" -s "emulator-$PHONE_PORT" forward tcp:5601 tcp:5601 >/dev/null && echo "== forwarded tcp:5601 on the phone for the watch's Data Layer"
  fi
fi

cat <<'MSG'

Done. Phone: emulator-5554, watch: emulator-5556.

To sign in without an account, open Settings on the phone, tap the
"Registration" row ten times, switch Backend to Demo, then sign in with any
email and password; card setup accepts any phone number and the code 123456.

To try the hand-off to the watch, pair the two emulators first: on the
phone emulator sign in to the Play Store and install the companion watch
app ("Google Pixel Watch" or "Wear OS"), then in Android Studio open the
Device Manager, click the phone AVD's menu, choose "Pair Wearable" and pick
om_wear. Then "Transfer to watch" on the card screen.
MSG
