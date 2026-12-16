#!/usr/bin/env bash
# Optional cross-linker. XWIN is a local xwin Windows SDK/CRT splat.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${XWIN:=${HOME}/.cache/cargo-xwin/xwin}"
export LIB="$XWIN/crt/lib/x86_64;$XWIN/sdk/lib/um/x86_64;$XWIN/sdk/lib/ucrt/x86_64"
mkdir -p build/win-obj
objects=()
for shard in build/windows-ir/*.ll; do
    obj="build/win-obj/$(basename "$shard" .ll).obj"
    clang --target=x86_64-pc-windows-msvc -Wno-override-module -O2 -c "$shard" -o "$obj"
    objects+=("$obj")
done
lld-link /out:build/casket.exe /subsystem:console /opt:ref /machine:x64 "${objects[@]}" \
    kernel32.lib synchronization.lib bcrypt.lib ws2_32.lib legacy_stdio_definitions.lib \
    libcmt.lib libucrt.lib libvcruntime.lib advapi32.lib userenv.lib
if [[ ${1:-} == --fixture ]]; then
    clang-cl --target=x86_64-pc-windows-msvc -fuse-ld=lld-link /nologo /MT /W4 /O2 \
        /imsvc "$XWIN/crt/include" /imsvc "$XWIN/sdk/include/ucrt" \
        /imsvc "$XWIN/sdk/include/um" /imsvc "$XWIN/sdk/include/shared" \
        /Fobuild/fixture.obj /Febuild/fixture.exe tests/windows.c /link ws2_32.lib advapi32.lib
fi
