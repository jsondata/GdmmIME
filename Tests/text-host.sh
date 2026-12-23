#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/GdmmTextHost.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>local.GdmmIME.TextHost</string>
    <key>CFBundleExecutable</key><string>GdmmTextHost</string>
    <key>CFBundleName</key><string>猫猫输入测试</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
xcrun clang -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=13.0 \
    Tests/TextHost.m -framework Cocoa -framework Carbon -o "$app/Contents/MacOS/GdmmTextHost"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ "${1:-}" == --build-only ]]; then
    printf '%s\n' "$app"
else
    open "$app"
fi
