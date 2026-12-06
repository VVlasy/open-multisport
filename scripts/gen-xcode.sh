#!/usr/bin/env bash
# Builds the shared Kotlin XCFramework and regenerates the Xcode project.
# Run this after any change under shared/ or to iosApp/project.yml.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-debug}"   # debug | release

# The team id is not a secret - it is stamped into every built binary - and a
# project generated without it cannot device-sign, which has repeatedly left
# stale device builds masquerading as fresh ones. Default it; override stands.
export OM_DEVELOPMENT_TEAM="${OM_DEVELOPMENT_TEAM:-BZTA6TG23C}"

[ "$(uname)" = "Darwin" ] || {
  echo "Apple targets can only be compiled on macOS (Kotlin/Native needs Xcode)." >&2
  exit 1
}
command -v xcodegen >/dev/null || { echo "xcodegen missing - run ./scripts/bootstrap-macos.sh" >&2; exit 1; }

case "$CONFIG" in
  debug)   TASK="assembleSharedDebugXCFramework";   OUT="shared/build/XCFrameworks/debug" ;;
  release) TASK="assembleSharedReleaseXCFramework"; OUT="shared/build/XCFrameworks/release" ;;
  *) echo "usage: $0 [debug|release]" >&2; exit 2 ;;
esac

echo "==> building the shared framework ($CONFIG)"
./gradlew "$TASK"

[ -d "$OUT/Shared.xcframework" ] || { echo "expected $OUT/Shared.xcframework" >&2; exit 1; }

echo "==> installing Shared.xcframework into iosApp/Frameworks"
rm -rf iosApp/Frameworks/Shared.xcframework
mkdir -p iosApp/Frameworks
cp -R "$OUT/Shared.xcframework" iosApp/Frameworks/

echo "==> slices in the framework"
/usr/libexec/PlistBuddy -c "Print :AvailableLibraries" \
  iosApp/Frameworks/Shared.xcframework/Info.plist 2>/dev/null \
  | grep -E 'LibraryIdentifier' || true

echo "==> writing iosApp/Brand.xcconfig from brand.properties"
brand_value() { sed -n "s/^$1=//p" brand.properties | head -n1; }
cat > iosApp/Brand.xcconfig <<XCCONFIG
// Generated from brand.properties by scripts/gen-xcode.sh - edit that file,
// not this one. Committed so a project generated without the script still
// carries a name.
BRAND_NAME = $(brand_value brand.name)
BRAND_DISPLAY_NAME = $(brand_value brand.displayName)
XCCONFIG

echo "==> generating the Xcode project"
(cd iosApp && xcodegen generate)

cat <<DONE

Done.

  open iosApp/OpenMultisport.xcodeproj

Run the OpenMultisport scheme on an iPhone simulator, or OpenMultisportWatch on
a watch simulator. The app starts on the demo provider, so the card and the
watch sync work before the real API has been captured.
DONE
