#!/usr/bin/env bash
# Runs everything that can be checked on the current machine.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

failures=0
step() { printf '\n=== %s ===\n' "$1"; }
check() { if "$@"; then echo "   ok"; else echo "   FAILED"; failures=$((failures + 1)); fi; }

step "shared Kotlin core (JVM tests)"
check ./gradlew :shared:jvmTest --console=plain -q

step "sniffing tools parse"
check python3 -m py_compile tools/sniff/mitm_addon.py tools/sniff/analyze.py tools/sniff/replay.py

step "shell scripts parse"
for script in tools/sniff/*.sh scripts/*.sh; do
  printf '%s' "  $script"
  check bash -n "$script"
done

if [ "$(uname)" = "Darwin" ]; then
  step "Apple targets"
  check ./gradlew :shared:compileKotlinIosSimulatorArm64 :shared:compileKotlinWatchosSimulatorArm64 --console=plain -q
else
  printf '\n=== Apple targets ===\n   skipped (needs macOS)\n'
fi

if [ -n "${ANDROID_HOME:-}${ANDROID_SDK_ROOT:-}" ] || [ -f local.properties ]; then
  step "Android modules"
  check ./gradlew :androidApp:assembleDebug :wearApp:assembleDebug --console=plain -q
else
  printf '\n=== Android modules ===\n   skipped (no Android SDK)\n'
fi

printf '\n'
if [ "$failures" -eq 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
