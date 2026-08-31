#!/usr/bin/env bash
# One-time setup on the Mac for building the iPhone and Apple Watch apps.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

[ "$(uname)" = "Darwin" ] || { echo "This script is for macOS." >&2; exit 1; }

echo "==> checking Xcode"
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Installing the Xcode command line tools; rerun this script when it finishes."
  xcode-select --install
  exit 1
fi
xcodebuild -version

echo "==> checking the watchOS SDK"
if ! xcodebuild -showsdks | grep -qi watchos; then
  echo "No watchOS SDK found. Open Xcode > Settings > Components and install the" >&2
  echo "watchOS platform, then rerun." >&2
  exit 1
fi

echo "==> checking Java (needed for the shared Kotlin module)"
if ! command -v java >/dev/null 2>&1; then
  echo "Java 17+ is required. Install a JDK (for example: brew install --cask temurin@21)." >&2
  exit 1
fi
java -version 2>&1 | head -1

echo "==> checking XcodeGen"
if ! command -v xcodegen >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    echo "Installing XcodeGen via Homebrew"
    brew install xcodegen
  else
    echo "XcodeGen is missing and Homebrew is not installed." >&2
    echo "Install Homebrew (https://brew.sh) then: brew install xcodegen" >&2
    exit 1
  fi
fi
xcodegen --version

echo "==> optional: mitmproxy for API capture"
if [ ! -d tools/sniff/.venv ]; then
  echo "    run ./tools/sniff/setup.sh when you are ready to map the API"
fi

cat <<'DONE'

Setup looks good. Next:

  ./scripts/gen-xcode.sh        build the shared framework and generate the Xcode project
  open iosApp/OpenMultisport.xcodeproj

Set your signing team first, either by exporting it:

  export OM_DEVELOPMENT_TEAM=ABCDE12345

or by selecting it in Xcode under Signing & Capabilities for both targets.
DONE
