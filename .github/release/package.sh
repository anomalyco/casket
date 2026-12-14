#!/usr/bin/env bash
# Run without publishing credentials. tarballs and npm package both carry
# the same native bytes; npm install runs no scripts and fetches no binaries.
set -euo pipefail
v=${VERSION:?}
[[ $v =~ ^[0-9]+\.[0-9]+\.[0-9]+(-dev-[0-9]+)?$ ]]
base=$PWD/dist
mkdir -p "$base" staging/pkg/bin
for target in linux-x64 macos-arm64; do
  mkdir -p "staging/$target"
  install -m755 "staging/casket-$target" "staging/$target/casket"
  install -m755 "staging/casket-$target" "staging/pkg/bin/casket-$target"
  tar czf "$base/casket-$v-$target.tar.gz" -C "staging/$target" casket
done
cp README.md staging/pkg/
cat >staging/pkg/package.json <<JSON
{
  "name": "@anomaly/casket",
  "version": "$v",
  "description": "Native build isolation for Linux and macOS",
  "repository": {"type":"git","url":"git+https://github.com/anomalyco/casket.git"},
  "bin": {"casket": "bin/casket"},
  "os": ["linux","darwin"],
  "cpu": ["x64","arm64"],
  "publishConfig": {"access":"public"}
}
JSON
cat >staging/pkg/bin/casket <<'SH'
#!/bin/sh
set -eu
p=$0
while [ -L "$p" ]; do
  link=$(readlink "$p")
  case "$link" in /*) p=$link ;; *) p=$(dirname "$p")/$link ;; esac
done
case "$(uname -sm)" in
  'Linux x86_64') target=linux-x64 ;;
  'Darwin arm64') target=macos-arm64 ;;
  *) echo 'Casket requires Linux x86-64 or macOS arm64.' >&2; exit 1 ;;
esac
exec "$(dirname "$p")/casket-$target" "$@"
SH
chmod 755 staging/pkg/bin/casket
(cd staging/pkg && npm pack --ignore-scripts --quiet --pack-destination "$base")
bash .github/release/npm.sh --dry-run --offline
npm install --prefix staging/smoke --offline --ignore-scripts --no-audit --no-fund "$base/anomaly-casket-$v.tgz"
test "$(staging/smoke/node_modules/.bin/casket --version)" = "casket $v"
linux=$(sha256sum "$base/casket-$v-linux-x64.tar.gz" | cut -d' ' -f1)
mac=$(sha256sum "$base/casket-$v-macos-arm64.tar.gz" | cut -d' ' -f1)
origin=https://anoma.ly/release/casket/files
cat >"$base/PKGBUILD" <<PKG
# Maintainer: Anomaly <releases@anoma.ly>
pkgname=casket-sandbox-bin
pkgver=${v//-/.}
pkgrel=1
pkgdesc='Native build isolation for cooperative build processes'
arch=('x86_64')
url='https://anoma.ly/release/casket/cli/stable.json'
license=('LicenseRef-proprietary')
depends=('glibc>=2.36')
conflicts=('casket')
options=('!strip' '!debug')
source=('$origin/$linux/casket-$v-linux-x64.tar.gz')
sha256sums=('$linux')

package() {
    install -Dm755 "\$srcdir/casket" "\$pkgdir/usr/bin/casket"
}
PKG
cat >"$base/casket.rb" <<RB
class Casket < Formula
  desc "Native build isolation for cooperative build processes"
  homepage "https://anoma.ly/release/casket/cli/stable.json"
  version "$v"

  on_macos do
    depends_on arch: :arm64
    url "$origin/$mac/casket-$v-macos-arm64.tar.gz"
    sha256 "$mac"
  end

  on_linux do
    depends_on arch: :x86_64
    url "$origin/$linux/casket-$v-linux-x64.tar.gz"
    sha256 "$linux"
  end

  def install
    bin.install "casket"
  end

  test do
    assert_equal "casket #{version}", shell_output("#{bin}/casket --version").strip
  end
end
RB
if command -v makepkg >/dev/null; then
  (cd dist && makepkg --printsrcinfo > .SRCINFO)
else
  docker run --rm -v "$base:/pkg:ro" archlinux:base-devel bash -ec '
    useradd -m builder
    cp /pkg/PKGBUILD /pkg/*linux-x64.tar.gz /home/builder/
    cd /home/builder
    runuser -u builder -- makepkg --printsrcinfo
    runuser -u builder -- makepkg --nodeps --nocheck -f >&2
  ' >dist/.SRCINFO
fi
grep -q 'pkgbase = casket-sandbox-bin' dist/.SRCINFO
ruby -c dist/casket.rb
(cd dist && sha256sum .SRCINFO PKGBUILD casket.rb *.tar.gz *.tgz > SHA256SUMS)
