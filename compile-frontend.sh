#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
contents="$1"
deps="$PWD/.build/deps"
source="$deps/squirrel-source/sources"
rime="$deps/librime-source"
bootstrap=Sources/main.m
swift_sources=(Sources/Frontend.swift Sources/SquirrelInputController.swift
               Sources/CatSettings.swift Sources/SkinPackage.swift Sources/CandidateGrid.swift Sources/CandidateGlyphCoverage.swift
               Sources/LocalSuggestions.swift Sources/RecentCandidateChoices.swift
               Sources/PreferencesWindow.swift Sources/ContextModel.swift Sources/InputOptions.swift Sources/RimeLexicon.swift
               Sources/MixedInput.swift Sources/PersonalLibrary.swift Sources/LibraryWindow.swift)
architectures=("$(uname -m)")
if [[ "${2:-}" == --test ]]; then
    bootstrap=Tests/Frontend.m
    swift_sources+=(-D FRONTEND_TEST Tests/ConfigureTests.swift)
    if [[ "${GDMM_OPTIMIZED_TESTS:-0}" == 1 ]]; then swift_sources+=(-O); fi
elif [[ "${2:-}" == --universal ]]; then
    architectures=(arm64 x86_64)
    swift_sources+=(-O)
fi
scratch=$(mktemp -d "$PWD/.build/compile.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
patch -s -o "$scratch/SquirrelPanel.swift" "$source/SquirrelPanel.swift" Sources/Patches/SquirrelPanel.patch
patch -s -o "$scratch/SquirrelView.swift" "$source/SquirrelView.swift" Sources/Patches/SquirrelView.patch
slices=()
for arch in "${architectures[@]}"; do
    target="$arch-apple-macosx13.0"
    xcrun clang -target "$target" -fobjc-arc -Wall -Wextra -Wno-deprecated-declarations \
        -I "$rime/src" -c "$bootstrap" -o "$scratch/bootstrap.o"
    xcrun swiftc -whole-module-optimization -swift-version 5 -enable-bare-slash-regex -parse-as-library \
        -target "$target" -module-name GdmmIME -module-cache-path "$PWD/.build/modules" \
        -I "$rime/src" -I "$rime/include" -import-objc-header "$source/Squirrel-Bridging-Header.h" \
        "${swift_sources[@]}" \
        "$scratch/SquirrelPanel.swift" "$scratch/SquirrelView.swift" \
        "$source/"{SquirrelConfig,SquirrelTheme,MacOSKeyCodes,BridgingFunctions}.swift \
        "$scratch/bootstrap.o" "$contents/Frameworks/librime.1.dylib" \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
        -o "$scratch/$arch"
    slices+=("$scratch/$arch")
done
if [[ ${#slices[@]} == 1 ]]; then
    mv "${slices[0]}" "$contents/MacOS/GdmmIME"
else
    xcrun lipo -create "${slices[@]}" -output "$contents/MacOS/GdmmIME"
fi
