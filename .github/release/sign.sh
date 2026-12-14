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
# spctl assesses app bundles. For a standalone Mach-O, ask codesign to
# check the notarization ticket and the expected Developer ID identity.
codesign --verify --strict --check-notarization \
  -R='anchor apple generic and identifier "ly.anoma.casket" and certificate leaf[subject.OU] = "5NZ4Q7NXJ4" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
