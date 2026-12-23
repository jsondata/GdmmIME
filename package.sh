#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/.build/gdmm.app"
case "${1:-}" in
    "") ./build.sh ;;
    --built) ;;
    --release-stage)
        # release.sh signs a disposable app copy and reuses all package checks.
        [[ $# == 2 && -d "$2" ]]
        app="$2/gdmm.app"
        ;;
    *) echo "Usage: ./package.sh [--built]" >&2; exit 64 ;;
esac
cmp Resources/Info.plist "$app/Contents/Info.plist"
helper=重新启用猫猫输入法.command
cmp "Packaging/$helper" "$app/Contents/Resources/$helper"
[[ -x "$app/Contents/Resources/$helper" ]]
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
identifier=com.gdmm.pkg.inputmethod
stage=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/root" "$PWD/dist"
ditto --norsrc --noextattr --noacl "$app" "$stage/root/GdmmIME.app"
pkgbuild --root "$stage/root" --install-location "/Library/Input Methods" \
    --component-plist Packaging/Component.plist --ownership recommended \
    --scripts Packaging/Scripts \
    --identifier "$identifier" --version "$version" "$stage/GdmmIME.pkg"

# Installer resolves /Library relative to the single allowed home domain.
cat > "$stage/Distribution" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<installer-gui-script minSpecVersion="2">
    <title>猫猫输入法 $version</title>
    <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <domains enable_anywhere="false" enable_currentUserHome="true" enable_localSystem="false"/>
    <volume-check>
        <allowed-os-versions><os-version min="13.0"/></allowed-os-versions>
    </volume-check>
    <welcome file="Welcome.html" mime-type="text/html"/>
    <conclusion file="Conclusion.html" mime-type="text/html"/>
    <choices-outline><line choice="cat"/></choices-outline>
    <choice id="cat" title="猫猫输入法" visible="false"><pkg-ref id="$identifier"/></choice>
    <pkg-ref id="$identifier" version="$version" onConclusion="none">GdmmIME.pkg</pkg-ref>
</installer-gui-script>
XML
productbuild --distribution "$stage/Distribution" --package-path "$stage" \
    --resources Packaging/Pages "$stage/Installer.pkg"
[[ "$(/usr/sbin/installer -dominfo -pkg "$stage/Installer.pkg")" == CurrentUserHomeDirectory ]]
pkgutil --expand-full "$stage/Installer.pkg" "$stage/expanded"
component="$stage/expanded/GdmmIME.pkg"
for script in preinstall postinstall; do
    cmp "Packaging/Scripts/$script" "$component/Scripts/$script"
    [[ -x "$component/Scripts/$script" ]]
done
payload="$component/Payload/GdmmIME.app"
diff -qr "$app" "$payload"
codesign --verify --deep --strict --all-architectures "$payload"
for binary in MacOS/GdmmIME Frameworks/librime.1.dylib; do
    xcrun lipo "$payload/Contents/$binary" -verify_arch arm64 x86_64
done
output="$PWD/dist/猫猫输入法-$version-Universal.pkg"
if [[ "${1:-}" == --release-stage ]]; then
    output="$2/unsigned.pkg"
else
    cp "Packaging/$helper" "$PWD/dist/"
fi
mv "$stage/Installer.pkg" "$output"
shasum -a 256 "$output"
