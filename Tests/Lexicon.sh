#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/gdmm.app/Contents"
scratch=$(mktemp -d "$PWD/.build/lexicon.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun clang -target "$(uname -m)-apple-macosx13.0" -fobjc-arc -Wall -Wextra -Wno-deprecated-declarations \
    -I .build/deps/librime-source/src -c Tests/Lexicon.m -o "$scratch/lexicon.o"
xcrun swiftc -swift-version 5 -D LEXICON_TEST -parse-as-library -target "$(uname -m)-apple-macosx13.0" \
    -module-cache-path "$PWD/.build/modules" Sources/RimeLexicon.swift Tests/Lexicon.swift \
    "$scratch/lexicon.o" -framework Cocoa -framework Carbon -framework InputMethodKit \
    "$app/Frameworks/librime.1.dylib" -Xlinker -rpath -Xlinker "$app/Frameworks" -o "$scratch/test"
"$scratch/test" "$scratch/profile" "$app/SharedSupport"
