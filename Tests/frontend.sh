#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/gdmm.app/Contents"
info="$app/Info.plist"

expect_string() {
    local file="${3:-$info}"
    if [[ "$(plutil -extract "$1" raw -expect string -o - "$file")" != "$2" ]]; then
        printf '%s: expected %s = %s\n' "$file" "$1" "$2" >&2
        exit 1
    fi
}

expect_string CFBundleIdentifier com.gdmm.inputmethod.gdmm
expect_string TISInputSourceID com.gdmm.inputmethod.gdmm
expect_string CFBundleExecutable GdmmIME
expect_string InputMethodConnectionName "$(plutil -extract CFBundleIdentifier raw -o - "$info")_Connection"
expect_string InputMethodServerControllerClass GdmmInputController
expect_string InputMethodServerDelegateClass GdmmInputController
expect_string tsInputMethodIconFileKey Cat.pdf
expect_string CFBundleName gdmm
expect_string CFBundleDisplayName 猫猫输入法
for locale in zh-Hans en; do
    strings="$app/Resources/$locale.lproj/InfoPlist.strings"
    expect_string CFBundleName 猫猫输入法 "$strings"
    expect_string CFBundleDisplayName 猫猫输入法 "$strings"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.gdmm.inputmethod.gdmm' "$strings")" == 猫猫输入法 ]]
done
if [[ ! -x "$app/MacOS/GdmmIME" || "$(head -c 5 "$app/Resources/Cat.pdf")" != '%PDF-' ]]; then
    echo "Invalid gdmm.app executable or input method icon" >&2
    exit 1
fi

directory="$(mktemp -d "$PWD/.build/frontend.XXXXXXXX")"
trap 'rm -rf "$directory"' EXIT
contents="$directory/Test.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$app/Resources/Predictions.tsv" "$app/Resources/Cat.pdf" "$contents/Resources/"
swift -module-cache-path "$PWD/.build/modules" "$PWD/Sources/GenerateSkins.swift" "$contents/Resources/Skins"
if [[ -d Resources/Skins ]]; then
    for pkg in Resources/Skins/*.gdmm-skin; do
        [[ -f "$pkg" ]] || continue
        name="$(basename "$pkg" .gdmm-skin)"
        mkdir -p "$contents/Resources/Skins/$name"
        /usr/bin/ditto -x -k "$pkg" "$contents/Resources/Skins/$name"
    done
fi
cp "$info" "$contents/Info.plist"
for key in CFBundleIdentifier TISInputSourceID; do
    plutil -replace "$key" -string local.GdmmIME.Tests "$contents/Info.plist"
done
plutil -replace InputMethodConnectionName -string "GdmmTest_$$_Connection" "$contents/Info.plist"
ln -s "$app/SharedSupport" "$contents/SharedSupport"
ln -s "$app/Frameworks" "$contents/Frameworks"
./compile-frontend.sh "$contents" --test
"$contents/MacOS/GdmmIME" "$directory/profile" "$app/SharedSupport"
