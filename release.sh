#!/bin/bash
# Optional publisher workflow. No credentials are stored in this project.
# No upload, signing or timestamp request without all three explicit arguments.
set -euo pipefail
cd "$(dirname "$0")"
usage() {
    cat <<'USAGE'
自用离线包请运行 ./package.sh
如需公开分发，先运行 ./build.sh，再使用两种 Developer ID 证书的完整名称和已存入钥匙串的 notarytool 配置名。
./release.sh --notarize 'Developer ID Application: NAME (TEAMID)' 'Developer ID Installer: NAME (TEAMID)' PROFILE
此选项会向 Apple 请求时间戳，将安装包提交至 Apple 公证，并在通过后装订票据。
USAGE
}
if [[ $# == 0 || "$1" == --help ]]; then usage; exit 0; fi
if [[ $# != 4 || "$1" != --notarize || "$2" != 'Developer ID Application: '* ||
      "$3" != 'Developer ID Installer: '* || -z "$4" || "$4" == -* ]]; then
    usage >&2
    exit 64
fi
application="$2"
installer="$3"
profile="$4"
app="$PWD/.build/gdmm.app"
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
cmp Resources/Info.plist "$app/Contents/Info.plist"
codesign --verify --deep --strict --all-architectures "$app"
for tool in notarytool stapler; do xcrun --find "$tool" >/dev/null; done
identities=$(security find-identity -v)
for identity in "$application" "$installer"; do
    if ! grep -Fq -- "\"$identity\"" <<< "$identities"; then
        echo "找不到有效的开发者证书及配套私钥。请检查钥匙串。" >&2
        exit 1
    fi
done
if [[ "${application#Developer ID Application: }" != "${installer#Developer ID Installer: }" ]]; then
    echo "请使用同一开发者的应用和安装包证书。" >&2
    exit 1
fi

stage=$(mktemp -d "$PWD/.build/release.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
copy="$stage/gdmm.app"
ditto --norsrc --noextattr --noacl "$app" "$copy"
# Sign dependencies first. Preserve the original local package and application.
for target in "$copy/Contents/Frameworks/librime.1.dylib" "$copy"; do
    codesign --force --options runtime --timestamp --sign "$application" "$target"
    codesign --verify --strict --all-architectures "$target"
done
./package.sh --release-stage "$stage"
productsign --timestamp --sign "$installer" "$stage/unsigned.pkg" "$stage/signed.pkg"
pkgutil --check-signature "$stage/signed.pkg"
xcrun notarytool submit "$stage/signed.pkg" --keychain-profile "$profile" --wait --output-format plist >"$stage/result.plist"
if [[ "$(plutil -extract status raw -o - "$stage/result.plist")" != Accepted ]]; then
    plutil -p "$stage/result.plist" >&2
    exit 1
fi
xcrun stapler staple "$stage/signed.pkg"
xcrun stapler validate "$stage/signed.pkg"
pkgutil --check-signature "$stage/signed.pkg"
spctl --assess --type install --verbose "$stage/signed.pkg"
output="$PWD/dist/猫猫输入法-$version-Universal-Notarized.pkg"
cp Packaging/重新启用猫猫输入法.command "$PWD/dist/"
mv "$stage/signed.pkg" "$output"
shasum -a 256 "$output"
