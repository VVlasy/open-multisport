#!/usr/bin/env bash
# macOS only. Captures the iPhone's raw traffic over a Remote Virtual Interface.
#
# This sees every connection the phone makes, including ones that refuse to go
# through a proxy - which is exactly what you need to identify the API hosts of
# an app that pins its certificate. It shows hosts and TLS SNI, not payloads.
#
#   ./tools/sniff/rvi-capture.sh                 # auto-detect the connected iPhone
#   ./tools/sniff/rvi-capture.sh <device-udid>
set -euo pipefail

[ "$(uname)" = "Darwin" ] || { echo "rvictl is macOS only" >&2; exit 1; }
command -v rvictl >/dev/null || { echo "rvictl not found - install Xcode command line tools" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="$ROOT/captures"
mkdir -p "$OUT"

UDID="${1:-}"
if [ -z "$UDID" ]; then
  UDID="$(system_profiler SPUSBDataType 2>/dev/null \
    | awk '/iPhone/{found=1} found && /Serial Number:/{print $3; exit}')"
fi
[ -n "$UDID" ] || { echo "could not detect an iPhone - plug it in, trust the Mac, pass the UDID" >&2; exit 1; }

echo "==> starting remote virtual interface for $UDID"
rvictl -s "$UDID" >/dev/null
trap 'rvictl -x "$UDID" >/dev/null 2>&1 || true' EXIT

PCAP="$OUT/rvi-$(date +%Y%m%d-%H%M%S).pcap"
echo "==> capturing to $PCAP (Ctrl-C to stop), TLS server names printed live"
echo

sudo tcpdump -i rvi0 -n -s 0 -w "$PCAP" &
TCPDUMP_PID=$!
trap 'kill $TCPDUMP_PID 2>/dev/null || true; rvictl -x "$UDID" >/dev/null 2>&1 || true' EXIT

# Print the TLS SNI of each new connection so hosts show up as you tap around.
sudo tcpdump -i rvi0 -n -A 'tcp port 443 and (tcp[((tcp[12:1] & 0xf0) >> 2)] = 0x16)' 2>/dev/null \
  | grep -aoE '[a-z0-9.-]+\.(com|pl|net|org|io|cz|sk|eu|de)' \
  | sort -u --output=/dev/stdout || true
