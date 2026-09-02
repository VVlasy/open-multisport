#!/usr/bin/env bash
# Feeds the TestFlight workflow its eight secrets, from the machine that holds
# the signing material. Run once (and again only if a credential rotates):
#
#   ./scripts/set-testflight-secrets.sh
#
# Reads, and never prints:
#   - the Apple Distribution certificate + key (exported to a fresh .p12)
#   - the App Store Connect API key (~/.appstoreconnect/private_keys)
#   - the three App Store provisioning profiles
set -euo pipefail

REPO="VVlasy/open-multisport"
SCRATCH="${OM_SIGNING_DIR:?export OM_SIGNING_DIR to the directory holding dist.key, dist.pem and profiles/}"
KEY_ID="4428JY5RC5"
ISSUER_ID="9e3ffc7e-20f7-4279-8b9c-34f2e7767b86"

command -v gh >/dev/null || { echo "gh CLI missing" >&2; exit 1; }

P12_PASS=$(openssl rand -hex 16)
P12="$(mktemp -d)/dist.p12"
openssl pkcs12 -export -inkey "$SCRATCH/dist.key" -in "$SCRATCH/dist.pem" \
  -out "$P12" -passout pass:"$P12_PASS" -name "Apple Distribution"

base64 -i "$P12" | gh secret set OM_DIST_P12_B64 -R "$REPO"
printf '%s' "$P12_PASS" | gh secret set OM_DIST_P12_PASSWORD -R "$REPO"
base64 -i "$HOME/.appstoreconnect/private_keys/AuthKey_$KEY_ID.p8" | gh secret set OM_ASC_KEY_B64 -R "$REPO"
printf '%s' "$KEY_ID" | gh secret set OM_ASC_KEY_ID -R "$REPO"
printf '%s' "$ISSUER_ID" | gh secret set OM_ASC_ISSUER_ID -R "$REPO"
base64 -i "$SCRATCH/profiles/app.openmultisport.ios.mobileprovision" | gh secret set OM_PROFILE_APP_B64 -R "$REPO"
base64 -i "$SCRATCH/profiles/app.openmultisport.ios.watchkitapp.mobileprovision" | gh secret set OM_PROFILE_WATCH_B64 -R "$REPO"
base64 -i "$SCRATCH/profiles/app.openmultisport.ios.watchkitapp.cardface.mobileprovision" | gh secret set OM_PROFILE_WIDGET_B64 -R "$REPO"

rm -f "$P12"
echo "all eight secrets set on $REPO"
