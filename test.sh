#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/.build/gdmm.app/Contents"
if [[ ! -d "$app" ]]; then
    ./build.sh
fi
sandbox_dir="$(mktemp -d "$PWD/.build/test.XXXXXXXX")"
trap 'rm -rf "$sandbox_dir"' EXIT
xcrun clang -fobjc-arc -Wall -Wextra -Wno-deprecated-declarations \
    -I .build/deps/librime-source/src Tests/Smoke.m -framework Cocoa -framework Carbon -framework InputMethodKit \
    "$app/Frameworks/librime.1.dylib" -Wl,-rpath,"$app/Frameworks" -o "$sandbox_dir/smoke"
"$sandbox_dir/smoke" "$sandbox_dir/profile" "$app/SharedSupport" learn
"$sandbox_dir/smoke" "$sandbox_dir/profile" "$app/SharedSupport" verify
