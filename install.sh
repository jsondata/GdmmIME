#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/.build/gdmm.app"
methods="$HOME/Library/Input Methods"
destination="$methods/gdmm.app"
new_id=com.gdmm.inputmethod.gdmm
if [[ ! -d "$app" ]]; then ./build.sh; fi

bundle_id() {
    plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist"
}
codesign --verify --deep --strict "$app"
[[ "$(bundle_id "$app")" == "$new_id" && -x "$app/Contents/MacOS/GdmmIME" ]]
mkdir -p "$methods"

# Detect the original package by its identifier as well as its location.
previous=""
for candidate in "$methods/"{GdmmIME,gdmm,广电猫猫输入法,猫猫输入法,Maomao}.app; do
    [[ -e "$candidate" || -L "$candidate" ]] || continue
    if [[ -n "$previous" || -L "$candidate" ]]; then
        echo "发现多个猫猫输入法安装路径或符号链接，已停止安装，未替换任何应用。" >&2
        exit 1
    fi
    previous="$candidate"
done
old_id=""
old_state=disabled
if [[ -n "$previous" ]]; then
    old_id=$(bundle_id "$previous")
    case "$old_id" in
        "$new_id") old_executable=GdmmIME ;;
        com.guangdianmao.inputmethod.Maomao) old_executable=Maomao ;;
        com.guangdianmao.inputmethod.Cat) old_executable=GuangdianCatIME ;;
        *) echo "目标位置属于其他应用，停止安装" >&2; exit 1 ;;
    esac
    # Keep the path on in-place updates. A new ID needs a distinct path:
    # Keyboard Settings can otherwise grant access to the retired identity.
    if [[ "$old_id" == "$new_id" ]]; then
        destination="$previous"
    elif [[ "$previous" != "$methods/GdmmIME.app" ]]; then
        destination="$methods/GdmmIME.app"
    fi
fi
executable="$destination/Contents/MacOS/GdmmIME"

stage=$(mktemp -d "$methods/.GdmmIME.XXXXXXXX")
helper="$stage/install-sources"
restore=0
placed=0
cleanup() {
    if [[ "$restore" == 1 ]]; then
        echo "未确认新版输入源可用，正在撤回本次安装。" >&2
        if [[ "$placed" == 1 && -d "$destination" ]]; then
            if [[ "$old_id" != "$new_id" || "$old_state" == disabled ]]; then
                "$helper" disable "$new_id" || true
            fi
            pkill -u "$(id -u)" -f "^$executable( --preferences)?$" || true
            mv "$destination" "$stage/failed"
        fi
        if [[ -d "$stage/previous" ]]; then
            mv "$stage/previous" "$previous"
            "$helper" discover "$old_id" || true
        fi
        if [[ "$old_state" != disabled ]]; then
            "$previous/Contents/MacOS/$old_executable" --register || true
            if [[ "$old_state" == selected ]]; then "$helper" select "$old_id" || true; fi
        fi
    fi
    if [[ "$restore" == 0 || ! -e "$stage/previous" ]]; then rm -rf "$stage"; fi
}
trap cleanup EXIT
ditto "$app" "$stage/new"
codesign --verify --deep --strict "$stage/new"
xcrun swiftc -module-cache-path "$PWD/.build/modules" Sources/InstallSources.swift -o "$helper"
if [[ -n "$old_id" ]]; then
    # A compressed, app-only fallback cannot register as a second input method.
    mkdir -p "$PWD/.build/backups"
    backup="$PWD/.build/backups/$old_id-$(date +%Y%m%d-%H%M%S)-$$.zip"
    ditto -c -k --keepParent "$previous" "$backup"
    unzip -tq "$backup" >/dev/null
    echo "旧应用已备份到 $backup"
    old_state=$("$helper" state "$old_id")
    restore=1
    if [[ "$old_id" != "$new_id" ]]; then "$helper" disable "$old_id"; fi
    pkill -u "$(id -u)" -f "^$previous/Contents/MacOS/$old_executable( --preferences)?$" || true
    mv "$previous" "$stage/previous"
fi

restore=1
mv "$stage/new" "$destination"
placed=1
"$helper" discover "$new_id"
# The registration process can see a transient mapping. Check it again
# from a separate process before requesting authorization.
"$helper" verify "$new_id"
status=0
if ! "$executable" --check >/dev/null; then
    "$executable" --register || status=$?
fi
if [[ "$status" == 0 || "$status" == 2 ]]; then
    # TISEnableInputSource may return success before macOS shows its
    # consent sheet. Leave time to read the prompt and choose.
    for ((attempt = 1; attempt <= 120; attempt++)); do
        if [[ "$attempt" == 3 ]]; then
            echo "如果没有弹窗，请在系统设置 → 键盘 → 文字输入 → 编辑 → ＋ → 简体中文中添加猫猫输入法。"
        fi
        if [[ "$attempt" != 1 ]]; then sleep 1; fi
        "$helper" verify "$new_id"
        if "$executable" --check; then
            if [[ "$old_state" == selected ]]; then "$helper" select "$new_id"; fi
            # Clear stale per-app sandbox IntlDataCache copies so sandboxed apps
            # (such as WeChat) rebuild their input source index on next launch.
            cache_dir=$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)
            if [[ -n "$cache_dir" && -d "$cache_dir" && ! -L "$cache_dir" ]]; then
                for cache in "$cache_dir"/*/com.apple.IntlDataCache.le "$cache_dir"/*/com.apple.IntlDataCache.le.kbdx; do
                    if [[ -f "$cache" && ! -L "$cache" ]]; then
                        rm -f "$cache" 2>/dev/null || true
                    fi
                done
            fi
            restore=0
            echo "已安装 $destination"
            exit 0
        fi
    done
    if [[ -z "$old_id" ]]; then
        # A valid first install may still be waiting for the user's decision.
        restore=0
        echo "请在系统设置 → 键盘 → 文字输入 → 编辑中确认已添加猫猫输入法。" >&2
    fi
    exit 2
fi
exit 1
