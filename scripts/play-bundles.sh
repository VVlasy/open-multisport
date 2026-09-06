#!/usr/bin/env bash
# Builds the two Play bundles on this machine, signed with the upload key -
# the same thing the Google Play workflow does, for when CI minutes are out or
# a build needs uploading by hand.
#
#   OM_BUILD_NUMBER=42 ./scripts/play-bundles.sh
#
# OM_BUILD_NUMBER must climb with every upload (the phone bundle gets it as
# its versionCode, the watch bundle gets 1000000 + it). Reads the keystore and
# its passwords from $OM_SIGNING_DIR/play/, as scripts/set-play-secrets.sh
# leaves them. Without OM_SIGNING_DIR the bundles are debug-signed: fine for
# a look, useless for Play.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

: "${OM_BUILD_NUMBER:?set OM_BUILD_NUMBER to a number higher than the last upload}"

if [ -n "${OM_SIGNING_DIR:-}" ] && [ -f "$OM_SIGNING_DIR/play/upload.jks" ]; then
  # shellcheck disable=SC1091
  . "$OM_SIGNING_DIR/play/upload.env"
  export OM_UPLOAD_KEYSTORE="$OM_SIGNING_DIR/play/upload.jks"
  export OM_UPLOAD_KEYSTORE_PASSWORD="$KEYSTORE_PASSWORD"
  export OM_UPLOAD_KEY_ALIAS="$KEY_ALIAS"
  export OM_UPLOAD_KEY_PASSWORD="$KEY_PASSWORD"
  echo "==> signing with the upload key from $OM_SIGNING_DIR/play"
else
  echo "==> no upload keystore (OM_SIGNING_DIR unset or play/upload.jks missing) - debug-signed bundles"
fi

echo "==> build number $OM_BUILD_NUMBER: phone versionCode $OM_BUILD_NUMBER, watch $((1000000 + OM_BUILD_NUMBER))"
./gradlew :androidApp:bundleRelease :wearApp:bundleRelease --console=plain -q

cat <<DONE

Bundles:
  androidApp/build/outputs/bundle/release/androidApp-release.aab   -> Play Console, track internal
  wearApp/build/outputs/bundle/release/wearApp-release.aab         -> Play Console, Wear OS form factor, track internal
Mappings (upload alongside, for readable crash reports):
  androidApp/build/outputs/mapping/release/mapping.txt
  wearApp/build/outputs/mapping/release/mapping.txt
DONE
