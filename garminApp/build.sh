#!/usr/bin/env bash
# Builds the Connect IQ watch app on macOS or Linux. The PowerShell twin,
# build.ps1, documents the flags; this one takes the same ones.
#
#   ./build.sh                       # debug build for fenix7
#   ./build.sh -d fr965 -r           # release build for another product
#   ./build.sh --simulate            # run in the simulator
#   ./build.sh --sideload            # copy to a watch over USB (drive or MTP)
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
  # By process name, not command line: pgrep -f also matched a parent shell
  # whose own command line named the simulator, and the launch was skipped.
  if pgrep -x -q simulator; then return; fi
  if [ "$(uname)" = "Darwin" ]; then
    open -a "$sdk/bin/ConnectIQ.app"
  else
    "$sdk/bin/simulator" &
  fi
  sleep 10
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
  # monkeydo exits non-zero after a clean run, so the verdict is read from
  # its output; and a simulator still starting answers with nothing, so the
  # push is tried a few times.
  for attempt in 1 2 3 4; do
    "$sdk/bin/monkeydo" "$out" "$device" -t | tee bin/test-results.txt || true
    grep -q "RESULTS" bin/test-results.txt && break
    echo "(no answer from the simulator yet, attempt $attempt)" >&2
    sleep 5
  done
  if grep -q -E "FAILED|ERROR" bin/test-results.txt; then echo "Tests failed." >&2; exit 1; fi
  grep -q "PASSED" bin/test-results.txt || { echo "No test results in the simulator output." >&2; exit 1; }
  exit 0
fi

out="bin/OpenMultisport-$device.prg"
"$sdk/bin/monkeyc" -d "$device" -o "$out" -f monkey.jungle -y "$key" -w $release $typecheck
echo "Built: $out"

# Older watches mount as a drive with a GARMIN folder. Current ones (fenix 7,
# epix 2, the Forerunners in the manifest) are MTP devices, which macOS does
# not mount at all; libmtp (brew install libmtp) talks to them from the
# shell. mtp-sendfile names the file after the local one and takes the
# parent as a folder id - its path lookup does not resolve on a Garmin - so
# the .prg is staged under the name the watch will list and sent to the id
# of GARMIN/Apps, replacing a copy already there rather than adding one.
sideload_mtp() {
  command -v mtp-sendfile >/dev/null || {
    echo "No Garmin drive mounted and no libmtp. The watch is an MTP device: brew install libmtp, then run this again." >&2; exit 1; }
  local tree apps_id
  tree="$(mtp-folders 2>/dev/null | grep -v "extended association" || true)"
  apps_id="$(printf '%s\n' "$tree" | awk '$2 == "Apps" { print $1; exit }')"
  [ -n "$apps_id" ] || {
    echo "No Garmin watch over MTP. Plug it in, wake it, and make sure Android File Transfer or OpenMTP is not holding it." >&2; exit 1; }
  local staging; staging="$(mktemp -d)"
  cp "$out" "$staging/OpenMultisport.prg"
  local old
  old="$(mtp-files 2>/dev/null | grep -v "extended association" | awk -v p="$apps_id" '
    /^File ID:/ { id = $3 } /^ *Filename:/ { name = $2 }
    /^ *Parent ID:/ { if ($3 == p && name == "OpenMultisport.prg") print id }')"
  for id in $old; do mtp-delfile -n "$id" >/dev/null 2>&1 || true; done
  local result
  result="$(mtp-sendfile "$staging/OpenMultisport.prg" "$apps_id" 2>&1 | grep -v "extended association")"
  rm -rf "$staging"
  printf '%s\n' "$result" | grep -q "New file ID" || { printf '%s\n' "$result" | tail -3 >&2; echo "The send failed." >&2; exit 1; }
  echo "Sideloaded over MTP into GARMIN/Apps. Unplug the watch; the app appears in its apps list."
}

if [ -n "$sideload" ]; then
  target=""
  for candidate in /Volumes/GARMIN /run/media/*/GARMIN /media/*/GARMIN; do
    [ -d "$candidate/GARMIN/Apps" ] && target="$candidate/GARMIN/Apps" && break
  done
  if [ -n "$target" ]; then
    cp "$out" "$target/OpenMultisport.prg"; echo "Sideloaded to $target"
  else
    sideload_mtp
  fi
fi
[ -n "$simulate" ] && { start_simulator; "$sdk/bin/monkeydo" "$out" "$device"; }
exit 0
