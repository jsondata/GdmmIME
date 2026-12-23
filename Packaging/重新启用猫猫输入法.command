#!/bin/bash
# Double-click this script from Finder. No elevated rights, downloads or cache cleanup.
set -u
app="$HOME/Library/Input Methods/GdmmIME.app"
executable="$app/Contents/MacOS/GdmmIME"
if [[ ! -x "$executable" || -L "$app" || -L "$executable" ]] ||
   [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" != com.gdmm.inputmethod.gdmm ]] ||
   ! /usr/bin/codesign --verify --deep --strict "$app"; then
    echo "找不到完整的猫猫输入法。请在当前账户下重新安装后再试。" >&2
    exit 1
fi

echo "正在重新登记猫猫输入法。如果 macOS 弹出启用提示，请核对名称并点「允许」。"
"$executable" --register || echo "当前登录会话还未完成登记或授权。"
for ((attempt = 0; attempt < 12; attempt++)); do
    if "$executable" --check; then
        echo "请在菜单栏切换到猫猫，用「文本编辑」输入 nihao 再按空格。"
        echo "若菜单中仍不可选，请保存文稿，退出登录后重新登录。"
        exit 0
    fi
    /bin/sleep 1
done
echo "尚未确认启用。请在「系统设置 → 键盘 → 文字输入 → 编辑」中检查。"
echo "点「＋」，在「简体中文」中添加猫猫。若没有该项，请保存文稿，退出登录后重新登录。"
/usr/bin/open "x-apple.systempreferences:com.apple.Keyboard-Settings.extension" || true
exit 2
