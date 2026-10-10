#!/usr/bin/env bash
# Builds the Connect IQ watch app on macOS or Linux. The PowerShell twin,
# build.ps1, documents the flags; this one takes the same ones.
#
#   ./build.sh                       # debug build for fenix7
#   ./build.sh -d fr965 -r           # release build for another product
#   ./build.sh --simulate            # run in the simulator
#   ./build.sh --sideload            # copy to a USB-mounted watch
#   ./build.sh --package             # the store upload (.iq)
#   ./build.sh --strict              # the compiler's strict type check (-l 3)
#   ./build.sh --test                # the unit tests under test/, in the simulator
set -euo pipefail
cd "$(dirname "$0")"

device="fenix7"; release=""; sideload=""; simulate=""; package=""; typecheck=""; test=""
while [ $# -gt 0 ]; do
  case "$1" in
    -d) device="$2"; shift ;;
    -r|--release) release="-r" ;;
    --sideload) sideload=1 ;;
    --simulate) simulate=1 ;;
    --package) package=1 ;;
    --strict) typecheck="-l 3" ;;
    --test) test=1 ;;
    *) echo "unknown flag $1" >&2; exit 2 ;;
  esac
  shift
done

if [ -n "${CIQ_SDK:-}" ]; then
  sdk="$CIQ_SDK"
elif [ -f "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg" ]; then
  sdk="$(tr -d '\n' < "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
elif [ -f "$HOME/.Garmin/ConnectIQ/current-sdk.cfg" ]; then
  sdk="$(tr -d '\n' < "$HOME/.Garmin/ConnectIQ/current-sdk.cfg")"
else
  echo "No Connect IQ SDK found. Install one with the SDK Manager, or set CIQ_SDK." >&2; exit 1
fi
key="${CIQ_DEVELOPER_KEY:-$HOME/.garmin/connectiq/developer_key}"
[ -f "$key" ] || { echo "No developer key at $key (README.md, step 2)." >&2; exit 1; }

# monkeydo only pushes to a simulator that is already up. On macOS the SDK
# ships it as an app bundle; elsewhere as a binary that must stay running.
start_simulator() {
  if [ "$(uname)" = "Darwin" ]; then
    pgrep -q -f "ConnectIQ.app/Contents/MacOS" || { open -a "$sdk/bin/ConnectIQ.app"; sleep 8; }
  else
    pgrep -q -f "$sdk/bin/simulator" || { "$sdk/bin/simulator" & sleep 8; }
  fi
}

mkdir -p bin
if [ -n "$package" ]; then
  "$sdk/bin/monkeyc" -e -r -o bin/OpenMultisport.iq -f monkey.jungle -y "$key" -w
  echo "Store package: bin/OpenMultisport.iq"; exit 0
fi

if [ -n "$test" ]; then
  # A test build carries the (:test) functions; it is never the one that ships.
  out="bin/OpenMultisport-$device-test.prg"
  "$sdk/bin/monkeyc" -d "$device" -o "$out" -f monkey.jungle -y "$key" -w -t $typecheck
  start_simulator
  "$sdk/bin/monkeydo" "$out" "$device" -t | tee bin/test-results.txt
  if grep -q -E "FAILED|ERROR" bin/test-results.txt; then echo "Tests failed." >&2; exit 1; fi
  grep -q "PASSED" bin/test-results.txt || { echo "No test results in the simulator output." >&2; exit 1; }
  exit 0
fi

out="bin/OpenMultisport-$device.prg"
"$sdk/bin/monkeyc" -d "$device" -o "$out" -f monkey.jungle -y "$key" -w $release $typecheck
echo "Built: $out"

if [ -n "$sideload" ]; then
  target=""
  for candidate in /Volumes/GARMIN /run/media/*/GARMIN /media/*/GARMIN; do
    [ -d "$candidate/GARMIN/Apps" ] && target="$candidate/GARMIN/Apps" && break
  done
  [ -n "$target" ] || { echo "No Garmin watch mounted (looked for GARMIN/Apps). On macOS, Garmin watches mount only through Android File Transfer or OpenMTP." >&2; exit 1; }
  cp "$out" "$target/OpenMultisport.prg"; echo "Sideloaded to $target"
fi
[ -n "$simulate" ] && { start_simulator; "$sdk/bin/monkeydo" "$out" "$device"; }
exit 0
