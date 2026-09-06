#!/usr/bin/env bash
# Feeds the Google Play workflow its five secrets, from the machine that holds
# the signing material. Run once (and again only if a credential rotates):
#
#   ./scripts/set-play-secrets.sh
#
# Reads, and never prints, from $OM_SIGNING_DIR/play/:
#   - upload.jks          the upload keystore (created here if missing)
#   - upload.env          KEYSTORE_PASSWORD, KEY_ALIAS, KEY_PASSWORD (written with the keystore)
#   - service-account.json the Play Console service-account key with release access
#
# The upload key is not the app signing key: Play App Signing keeps that one,
# and a lost upload key can be reset from the console. Back the .jks up anyway.
set -euo pipefail

REPO="VVlasy/open-multisport"
DIR="${OM_SIGNING_DIR:?export OM_SIGNING_DIR to the directory that holds play/}/play"
mkdir -p "$DIR"

command -v gh >/dev/null || { echo "gh CLI missing" >&2; exit 1; }
command -v keytool >/dev/null || { echo "keytool missing - install a JDK" >&2; exit 1; }

if [ ! -f "$DIR/upload.jks" ]; then
  echo "==> no upload keystore yet - generating one at $DIR/upload.jks"
  PASS=$(openssl rand -hex 16)
  keytool -genkeypair -v -keystore "$DIR/upload.jks" -alias upload \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass "$PASS" -keypass "$PASS" \
    -dname "CN=OpenMultisport upload key, O=open-multisport" >/dev/null
  printf 'KEYSTORE_PASSWORD=%s\nKEY_ALIAS=upload\nKEY_PASSWORD=%s\n' "$PASS" "$PASS" > "$DIR/upload.env"
  chmod 600 "$DIR/upload.env"
fi
[ -f "$DIR/upload.env" ] || { echo "$DIR/upload.env missing - it holds the keystore passwords" >&2; exit 1; }
[ -f "$DIR/service-account.json" ] || {
  echo "$DIR/service-account.json missing - create a service account in Google Cloud, grant it" >&2
  echo "release access in Play Console > Users and permissions, and save its JSON key there." >&2
  exit 1
}

# shellcheck disable=SC1090
. "$DIR/upload.env"

base64 -i "$DIR/upload.jks" | gh secret set OM_UPLOAD_KEYSTORE_B64 -R "$REPO"
printf '%s' "$KEYSTORE_PASSWORD" | gh secret set OM_UPLOAD_KEYSTORE_PASSWORD -R "$REPO"
printf '%s' "$KEY_ALIAS" | gh secret set OM_UPLOAD_KEY_ALIAS -R "$REPO"
printf '%s' "$KEY_PASSWORD" | gh secret set OM_UPLOAD_KEY_PASSWORD -R "$REPO"
gh secret set OM_PLAY_SERVICE_ACCOUNT_JSON -R "$REPO" < "$DIR/service-account.json"

echo "all five secrets set on $REPO"
echo "upload certificate fingerprint (Play Console > App integrity wants this the first time):"
keytool -list -v -keystore "$DIR/upload.jks" -alias "$KEY_ALIAS" -storepass "$KEYSTORE_PASSWORD" | grep "SHA256:"
