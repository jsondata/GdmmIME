#!/bin/bash
# Test the shipped dictionary with an empty, short-lived Rime profile.
set -euo pipefail
cd "$(dirname "$0")/.."
contents="${1:-$PWD/.build/gdmm.app/Contents}"
frameworks="$contents/Frameworks"
test -s "$contents/SharedSupport/build/cat_exact.prism.bin"
directory="$(mktemp -d "$PWD/.build/typing-test.XXXXXXXX")"
trap 'rm -rf "$directory"' EXIT
mkdir "$directory/user"
xcrun clang -std=c11 -Wall -Wextra -I .build/deps/librime-source/src Tests/Typing.c \
    "$frameworks/librime.1.dylib" -Wl,-rpath,"$frameworks" -o "$directory/test"
"$directory/test" "$directory/user" "$contents/SharedSupport"
