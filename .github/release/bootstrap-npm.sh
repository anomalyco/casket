#!/usr/bin/env bash
# Run interactively as an npm scope owner. No credentials are stored by Casket.
set -euo pipefail
pkg=@anomaly/casket
npm whoami >/dev/null || { echo 'Run npm login first.' >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
status=$(curl -sS -w '%{http_code}' -o /dev/null 'https://registry.npmjs.org/@anomaly%2fcasket')
case "$status" in
  404)
    printf '%s\n' '{"name":"@anomaly/casket","version":"0.0.0","repository":{"type":"git","url":"git+https://github.com/anomalyco/casket.git"}}' > package.json
    npm publish --access public --ignore-scripts --tag placeholder
    ;;
  200) echo "$pkg already exists; verify its owner before granting trust." ;;
  *) echo "Registry returned $status" >&2; exit 1 ;;
esac
npm owner ls "$pkg"
npm trust list "$pkg"
npm trust github "$pkg" --repo anomalyco/casket --file release.yml --env release --allow-publish
npm trust list "$pkg"
