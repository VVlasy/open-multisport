#!/usr/bin/env bash
# Runs the capturing proxy and prints the settings to enter on the iPhone.
#
#   ./tools/sniff/capture.sh --discover              # which hosts does the app use?
#   ./tools/sniff/capture.sh                         # capture the default hosts
#   ./tools/sniff/capture.sh --hosts 'example\.com'  # capture specific hosts
#   ./tools/sniff/capture.sh --raw                   # do not redact (never commit)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
VENV="$HERE/.venv"

# On Windows a venv puts its executables in Scripts/, not bin/.
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) VBIN="Scripts"; EXE=".exe"; WINDOWS="true" ;;
  *)                    VBIN="bin";     EXE="";     WINDOWS="false" ;;
esac

MODE="capture"
HOSTS='(bsinternational|benefitsystems|multisport|kartamultisport)'
PORT="${OM_SNIFF_PORT:-8080}"
OUT="$ROOT/captures"
RAW="false"

while [ $# -gt 0 ]; do
  case "$1" in
    --discover) MODE="discovery"; shift ;;
    --hosts)    HOSTS="$2"; shift 2 ;;
    --port)     PORT="$2"; shift 2 ;;
    --out)      OUT="$2"; shift 2 ;;
    --raw)      RAW="true"; shift ;;
    -h|--help)  sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -x "$VENV/$VBIN/mitmdump$EXE" ] || { echo "run ./tools/sniff/setup.sh first" >&2; exit 1; }

lan_ip() {
  # Windows: the address on whichever interface holds the default gateway.
  if [ "$WINDOWS" = "true" ]; then
    ip="$(powershell.exe -NoProfile -Command '(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -ne $null } | Select-Object -First 1).IPv4Address.IPAddress' 2>/dev/null | tr -d '\r\n ')"
    [ -n "$ip" ] && { echo "$ip"; return; }
  fi
  # macOS
  if command -v ipconfig >/dev/null 2>&1; then
    for iface in en0 en1 en2; do
      ip="$(ipconfig getifaddr "$iface" 2>/dev/null || true)"
      [ -n "$ip" ] && { echo "$ip"; return; }
    done
  fi
  if command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
    [ -n "$ip" ] && { echo "$ip"; return; }
  fi
  ifconfig 2>/dev/null | awk '/inet /{if ($2 != "127.0.0.1") {print $2; exit}}'
}

IP="$(lan_ip || true)"
mkdir -p "$OUT"

cat <<BANNER

  open-multisport capture
  -----------------------
  mode        : $MODE
  host filter : /$HOSTS/
  redaction   : $([ "$RAW" = "true" ] && echo "OFF (raw - do not commit)" || echo "on")
  output      : $OUT

  On the iPhone: Settings > Wi-Fi > (i) next to your network > Configure Proxy
    Manual, Server ${IP:-<this-machine-ip>}, Port $PORT, Authentication off

  First time only, install the CA:
    1. with the proxy on, open http://mitm.it in Safari and install the iOS profile
    2. Settings > General > VPN & Device Management > install the profile
    3. Settings > General > About > Certificate Trust Settings > enable mitmproxy

  Ctrl-C when done - a summary is printed and written next to the capture.

BANNER

exec "$VENV/$VBIN/mitmdump$EXE" \
  --listen-port "$PORT" \
  --set connection_strategy=lazy \
  -s "$HERE/mitm_addon.py" \
  --set "om_mode=$MODE" \
  --set "om_hosts=$HOSTS" \
  --set "om_out=$OUT" \
  --set "om_raw=$RAW"
