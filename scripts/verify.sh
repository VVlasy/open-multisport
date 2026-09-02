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
for script in tools/sniff/*.sh scripts/*.sh iosApp/ci_scripts/*.sh; do
  printf '%s' "  $script"
  check bash -n "$script"
done

if [ "$(uname)" = "Darwin" ]; then
  step "Apple targets"
  check ./gradlew :shared:compileKotlinIosSimulatorArm64 :shared:compileKotlinWatchosSimulatorArm64 --console=plain -q

  # The Swift apps too, not only the Kotlin under them. A Kotlin API change
  # with an un-updated Swift caller compiles cleanly through everything above
  # and breaks the actual app - one shipped to main exactly that way. Building
  # the phone scheme compiles the watch app and the widget as dependencies.
  if command -v xcodegen >/dev/null 2>&1; then
    step "iOS + watchOS apps compile"
    # One chained check: run separately, a failed generate still left the old
    # project and framework on disk, and the build step happily compiled the
    # stale pair and printed ok under a step that had just said FAILED.
    check bash -c "./scripts/gen-xcode.sh && xcodebuild -project iosApp/OpenMultisport.xcodeproj -scheme OpenMultisport -destination 'generic/platform=iOS Simulator' -configuration Debug -quiet build"
  else
    printf '\n=== iOS + watchOS apps compile ===\n   skipped (xcodegen missing - run ./scripts/bootstrap-macos.sh)\n'
  fi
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
