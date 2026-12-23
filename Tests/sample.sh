#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
contents="${1:-$PWD/.build/gdmm.app/Contents}"
scratch=$(mktemp -d "$PWD/.build/sample.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/user"
xcrun clang -std=c11 -Wall -Wextra -I .build/deps/librime-source/src Tests/Sample.c \
  "$contents/Frameworks/librime.1.dylib" -Wl,-rpath,"$contents/Frameworks" -o "$scratch/test"
"$scratch/test" "$scratch/user" "$contents/SharedSupport"
