#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  seed)
    file=blood-0.0.23-linux-x86_64.tar.gz
    curl -fsSL --retry 3 --max-time 180 \
      "https://github.com/anomalyco/blood/releases/download/v0.0.23/$file" \
      -o "$RUNNER_TEMP/$file"
    cd "$RUNNER_TEMP"
    echo "22bc7b4896607dfc0d69dab91db54416b94367b81646e77d12054f682866ec9a  $file" | sha256sum -c -
    mkdir seed
    tar xzf "$file" -C seed
    ;;
  linux)
    version=${VERSION:?}
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-dev-[0-9]+)?$ ]]
    export BLOOD="$RUNNER_TEMP/seed/blood" BLOOD_STD_STORE="$RUNNER_TEMP/seed/std-store"
    export BLOOD_CACHE_DIR="$RUNNER_TEMP/blood-cache" BLOOD_DB="$RUNNER_TEMP/blood-store"
    [[ $("$BLOOD" --version) == 'blood 0.0.23 '* ]]
    sed -i "s/0.0.0-local/$version/" cli/main.blood
    make test
    test "$(build/casket --version)" = "casket $version"
    make mac-ir windows-ir
    mkdir -p staging
    cp build/casket staging/casket-linux-x64
    tar czf staging/windows-ir.tar.gz -C build windows-ir
    tar czf staging/mac-ir.tar.gz -C build mac-ir
    ;;
  mac)
    tar xzf staging/mac-ir.tar.gz -C staging
    clang -O2 -Wno-override-module staging/mac-ir/*.ll -o staging/casket-macos-arm64
    test "$(staging/casket-macos-arm64 --version)" = "casket $VERSION"
    for test in validation integration lifetime race toolchain; do
      python3 "tests/$test.py" "$PWD/staging/casket-macos-arm64"
    done
    ;;
  *) exit 2 ;;
esac
