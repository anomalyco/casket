#!/usr/bin/env bash
set -euo pipefail
: "${CASKET_NOTARY_KEY_ID:?}" "${CASKET_NOTARY_ISSUER:?}"
app=staging/casket-macos-arm64
chmod 755 "$app"
codesign --force --sign "$CASKET_SIGNING_IDENTITY" --keychain "$CASKET_KEYCHAIN" \
  --identifier ly.anoma.casket --options runtime --timestamp "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" "$RUNNER_TEMP/casket.zip"
xcrun notarytool submit "$RUNNER_TEMP/casket.zip" --wait \
  --key "$CASKET_NOTARY_KEY" --key-id "$CASKET_NOTARY_KEY_ID" --issuer "$CASKET_NOTARY_ISSUER" \
  --output-format json | jq -e '.status == "Accepted"'
spctl --assess --type execute "$app"
