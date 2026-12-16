#!/usr/bin/env bash
set -euo pipefail
client="$RUNNER_TEMP/client.sh"
curl -fsS --retry 3 --max-time 60 https://anoma.ly/release/client.sh -o "$client"
echo "1bd87dd8ee6249d7d2ace5c407edd79b9e5d667814eae4b508d5b28c355c630c  $client" | sha256sum -c -
case "$1" in
  publish)
    jq -n --arg channel "$CHANNEL" --arg version "$VERSION" \
      '{channel:$channel,version:$version,distributions:[{kind:"direct"}]}' > "$RUNNER_TEMP/release.json"
    bash "$client" publish --app casket --artifact cli --release "$RUNNER_TEMP/release.json" \
      --target "linux-x64=dist/casket-$VERSION-linux-x64.tar.gz" \
      --target "windows-x64=dist/casket-$VERSION-windows-x64.zip" \
      --target "macos-arm64=dist/casket-$VERSION-macos-arm64.tar.gz" --verify-downloads ;;
  aur|npm|brew)
    entry=$(jq -cn --arg kind "$1" --arg version "$VERSION" --arg command "$2" \
      '{kind:$kind,version:$version,command:$command}')
    bash "$client" distribution --app casket --artifact cli --channel stable --entry "$entry" ;;
  *) exit 2 ;;
esac
