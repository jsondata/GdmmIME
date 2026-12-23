#!/bin/bash
set -euo pipefail
for app in "$HOME/Library/Input Methods/"{GdmmIME,gdmm,广电猫猫输入法,猫猫输入法,Maomao}.app; do
    [[ -d "$app" ]] || continue
    case "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" in
        com.gdmm.inputmethod.gdmm) executable=GdmmIME ;;
        com.guangdianmao.inputmethod.Cat) executable=GuangdianCatIME ;;
        *) continue ;;
    esac
    # LaunchServices only passes --args on a cold start.
    open -g "$app" --args --preferences
    exec "$app/Contents/MacOS/$executable" --show-preferences
done
echo "未找到已安装的猫猫输入法。" >&2
exit 1
