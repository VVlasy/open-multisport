#!/usr/bin/env bash
# Installs mitmproxy into a local virtualenv and generates its CA certificate.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV="$HERE/.venv"

# On Windows a venv puts its executables in Scripts/, not bin/.
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) VBIN="Scripts"; EXE=".exe" ;;
  *)                    VBIN="bin";     EXE=""     ;;
esac

# `python3` on Windows is usually the Microsoft Store stub, which resolves but
# does not run. Pick the first interpreter that actually reports a version.
PY=""
for cand in python3 python py; do
  command -v "$cand" >/dev/null 2>&1 || continue
  if "$cand" --version >/dev/null 2>&1; then PY="$cand"; break; fi
done
[ -n "$PY" ] || { echo "python 3 is required" >&2; exit 1; }

if [ ! -d "$VENV" ]; then
  echo "==> creating virtualenv at $VENV  (using $PY $("$PY" --version 2>&1))"
  "$PY" -m venv "$VENV"
fi

echo "==> installing mitmproxy"
"$VENV/$VBIN/python$EXE" -m pip install --quiet --upgrade pip
"$VENV/$VBIN/python$EXE" -m pip install --quiet -r "$HERE/requirements.txt"

# mitmproxy writes its CA to ~/.mitmproxy on first start.
if [ ! -f "$HOME/.mitmproxy/mitmproxy-ca-cert.pem" ]; then
  echo "==> generating mitmproxy CA certificate"
  timeout 20 "$VENV/$VBIN/mitmdump$EXE" -q --listen-port 0 >/dev/null 2>&1 || true
fi

echo
echo "mitmproxy : $("$VENV/$VBIN/mitmdump$EXE" --version | head -1)"
echo "CA cert   : $HOME/.mitmproxy/mitmproxy-ca-cert.pem"
echo
echo "Next: ./tools/sniff/capture.sh --discover     (see docs/SNIFFING.md)"
