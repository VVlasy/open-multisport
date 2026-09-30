#!/usr/bin/env bash
# Captures the Google Play screenshots from the emulators: the phone's card,
# alerts and settings screens into build/store/android/<lang>/, and - when
# the paired om_wear emulator is up with the card mirrored on it - the
# watch's code and face pages into build/store/wear/<lang>/. The Android
# side of the camera in iosApp/OpenMultisportUITests - see docs/PLAYSTORE.md
# for the one-time sign-in that has to happen first.
#
#   scripts/android-screenshots.sh              # en cs sk bg hr tr
#   scripts/android-screenshots.sh en cs        # just these
#
# The language is set per app with Android 13's per-app locale command, so
# the emulator's own language never changes; the status bar goes into demo
# mode (9:41, full battery, Wi-Fi, no carrier), which is what App Store
# captures show too. The watch takes its language from the phone's next
# snapshot push, which a relaunch of the phone app provides - but only while
# the card is on the phone; a watch that holds the card gets no pushes.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
ADB="$SDK/platform-tools/adb"
SERIAL="${OM_PHONE_SERIAL:-emulator-5554}"
WEAR="${OM_WEAR_SERIAL:-emulator-5556}"
PACKAGE="app.openmultisport.android"
WEAR_ACTIVITY="app.openmultisport.wear.WearMainActivity"
OUT="$ROOT/build/store/android"
WEAR_OUT="$ROOT/build/store/wear"

# A case, not an associative array: macOS ships bash 3.2, which has none.
locale_for() {
  case "$1" in
    en) echo en-US ;; cs) echo cs-CZ ;; sk) echo sk-SK ;; bg) echo bg-BG ;; hr) echo hr-HR ;; tr) echo tr-TR ;;
    *) echo "unknown language $1" >&2; exit 2 ;;
  esac
}
LANGS=("$@"); [ ${#LANGS[@]} -gt 0 ] || LANGS=(en cs sk bg hr tr)

"$ADB" -s "$SERIAL" get-state >/dev/null 2>&1 || { echo "no device at $SERIAL - scripts/android-emulators.sh phone first" >&2; exit 1; }
HAVE_WEAR=0
if "$ADB" -s "$WEAR" get-state >/dev/null 2>&1; then
  HAVE_WEAR=1
  read -r WW WH < <("$ADB" -s "$WEAR" shell wm size | sed -E 's/.*: ([0-9]+)x([0-9]+).*/\1 \2/')
  echo "watch at $WEAR (${WW}x${WH}): capturing it too"
else
  echo "no watch at $WEAR: phone only (scripts/android-emulators.sh wear, paired in Android Studio, for the watch)"
fi

# Tab bar positions on the 1080x2400 Pixel profile the emulator script creates.
read -r W H < <("$ADB" -s "$SERIAL" shell wm size | sed -E 's/.*: ([0-9]+)x([0-9]+).*/\1 \2/')
TAB_Y=$(( H * 2226 / 2400 )); CARD_X=$(( W * 173 / 1080 )); ALERTS_X=$(( W * 539 / 1080 )); SETTINGS_X=$(( W * 906 / 1080 ))

demo() { "$ADB" -s "$SERIAL" shell am broadcast -a com.android.systemui.demo -e command "$@" >/dev/null; }
"$ADB" -s "$SERIAL" shell settings put global sysui_demo_allowed 1
demo enter; demo clock -e hhmm 0941; demo battery -e level 100 -e plugged false
demo network -e mobile hide; demo network -e wifi show -e level 4 -e fully true; demo notifications -e visible false

shot() { "$ADB" -s "$SERIAL" exec-out screencap -p > "$1"; }
wearshot() { "$ADB" -s "$WEAR" exec-out screencap -p > "$1"; }

for lang in "${LANGS[@]}"; do
  mkdir -p "$OUT/$lang"
  "$ADB" -s "$SERIAL" shell cmd locale set-app-locales "$PACKAGE" --user 0 --locales "$(locale_for "$lang")" >/dev/null
  "$ADB" -s "$SERIAL" shell am force-stop "$PACKAGE"
  "$ADB" -s "$SERIAL" shell am start -n "$PACKAGE/.MainActivity" >/dev/null
  # A cold start can outlast the splash by a good margin; wait until the
  # capture is no longer the near-empty splash.
  for _ in $(seq 1 10); do sleep 3; shot "$OUT/$lang/card.png"; [ "$(stat -f %z "$OUT/$lang/card.png")" -gt 150000 ] && break; done
  "$ADB" -s "$SERIAL" shell input tap "$ALERTS_X" "$TAB_Y"; sleep 3; shot "$OUT/$lang/alerts.png"
  "$ADB" -s "$SERIAL" shell input tap "$SETTINGS_X" "$TAB_Y"; sleep 3; shot "$OUT/$lang/settings.png"
  "$ADB" -s "$SERIAL" shell input tap "$CARD_X" "$TAB_Y"; sleep 1
  echo "$lang: card, alerts, settings"

  if [ "$HAVE_WEAR" = 1 ]; then
    # The phone's launch above pushed the language; a relaunch of the watch
    # app draws in it. The QR page first, then the tap zone in the lower
    # half jumps to the face.
    mkdir -p "$WEAR_OUT/$lang"
    "$ADB" -s "$WEAR" shell am force-stop "$PACKAGE"
    "$ADB" -s "$WEAR" shell am start -n "$PACKAGE/$WEAR_ACTIVITY" >/dev/null
    sleep 10
    wearshot "$WEAR_OUT/$lang/card.png"
    "$ADB" -s "$WEAR" shell input tap $(( WW / 2 )) $(( WH * 91 / 100 )); sleep 2
    wearshot "$WEAR_OUT/$lang/face.png"
    echo "$lang: watch code and face"
  fi
done

"$ADB" -s "$SERIAL" shell cmd locale set-app-locales "$PACKAGE" --user 0 --locales en-US >/dev/null
demo exit
echo "wrote $OUT/<lang>/{card,alerts,settings}.png"
[ "$HAVE_WEAR" = 1 ] && echo "wrote $WEAR_OUT/<lang>/{card,face}.png"
exit 0
