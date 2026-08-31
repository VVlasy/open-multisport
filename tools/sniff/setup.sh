#!/usr/bin/env bash
# Installs mitmproxy into a local virtualenv and generates its CA certificate.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV="$HERE/.venv"

command -v python3 >/dev/null || { echo "python3 is required" >&2; exit 1; }

if [ ! -d "$VENV" ]; then
  echo "==> creating virtualenv at $VENV"
  python3 -m venv "$VENV"
fi

echo "==> installing mitmproxy"
"$VENV/bin/pip" install --quiet --upgrade pip
"$VENV/bin/pip" install --quiet -r "$HERE/requirements.txt"

# mitmproxy writes its CA to ~/.mitmproxy on first start.
if [ ! -f "$HOME/.mitmproxy/mitmproxy-ca-cert.pem" ]; then
  echo "==> generating mitmproxy CA certificate"
  "$VENV/bin/mitmdump" --version >/dev/null 2>&1 || true
  timeout 8 "$VENV/bin/mitmdump" -q --listen-port 0 >/dev/null 2>&1 || true
fi

echo
echo "mitmproxy : $("$VENV/bin/mitmdump" --version | head -1)"
echo "CA cert   : $HOME/.mitmproxy/mitmproxy-ca-cert.pem"
echo
echo "Next: ./tools/sniff/capture.sh --discover     (see docs/SNIFFING.md)"
