#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  seed)
    file=blood-linux-x64-ci.tar.gz
    # Draft releases are absent from the by-tag endpoint.
    gh api -H 'Accept: application/octet-stream' "repos/$GITHUB_REPOSITORY/releases/assets/882250937" > "$RUNNER_TEMP/$file"
    cd "$RUNNER_TEMP"
    echo "e54c94ba9d7fe688f645e20326b542cfb9616b597212b4c8bbc213ea0e795fea  $file" | sha256sum -c -
    mkdir seed
    tar xzf "$file" -C seed
    ;;
  linux)
    version=${VERSION:?}
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-dev-[0-9]+)?$ ]]
    export BLOOD="$RUNNER_TEMP/seed/blood" BLOOD_STD_STORE="$RUNNER_TEMP/seed/std-store"
    (cd "$RUNNER_TEMP/seed"; ./blood build --std-store "$BLOOD_STD_STORE")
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
