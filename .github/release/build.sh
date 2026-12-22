#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  seed)
    file=blood-0.0.18-linux-x86_64.tar.gz
    # Draft releases are absent from the by-tag endpoint.
    gh api -H 'Accept: application/octet-stream' "repos/$GITHUB_REPOSITORY/releases/assets/919113146" > "$RUNNER_TEMP/$file"
    cd "$RUNNER_TEMP"
    echo "ec2498ae0e45470468e45f95a1bf99252517fa20f1eee1e14602387c369d0101  $file" | sha256sum -c -
    mkdir seed
    tar xzf "$file" -C seed
    ;;
  linux)
    version=${VERSION:?}
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-dev-[0-9]+)?$ ]]
    export BLOOD="$RUNNER_TEMP/seed/blood" BLOOD_STD_STORE="$RUNNER_TEMP/seed/std-store"
    [[ $("$BLOOD" --version) == 'blood 0.0.18 '* ]]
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
