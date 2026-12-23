import Carbon
import Foundation

// Installer only. Restrict changes to this project's previous and current IDs.
private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

private func enabled(_ id: String) -> TISInputSource? {
    var filter = [kTISPropertyInputSourceID!: id as CFString]
    // A system keyboard layout and its parent bundle can have different IDs.
    if !id.hasPrefix("com.apple.") { filter[kTISPropertyBundleID] = id as CFString }
    let sources = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource]
    return sources?.first
}

private func property(_ source: TISInputSource, _ key: CFString) -> String? {
    guard let value = TISGetInputSourceProperty(source, key) else { return nil }
    return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
}

// A source ID alone can initially resolve to a previous bundle in Keyboard Settings.
// Read the entire match set so a stale duplicate never looks like a successful migration.
private func registered(_ id: String) -> Bool {
    let filter = [kTISPropertyInputSourceID: id as CFString] as CFDictionary
    guard let all = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
          all.count == 1, let input = all.first,
          property(input, kTISPropertyBundleID) == id else { return false }
    return true
}

private func selectedID() -> String {
    guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let value = TISGetInputSourceProperty(current, kTISPropertyInputSourceID) else {
        fail("无法确认当前输入源")
    }
    return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
}

private func selectSource(_ source: TISInputSource, id: String) {
    let result = TISSelectInputSource(source)
    guard result == noErr else { fail("无法切换输入源 \(id) (\(result))") }
    for _ in 0..<12 {
        if selectedID() == id { return }
        Thread.sleep(forTimeInterval: 0.1)
    }
    fail("切换到 \(id) 未生效")
}

let arguments = CommandLine.arguments
guard arguments.count == 3,
      ["com.gdmm.inputmethod.gdmm", "com.guangdianmao.inputmethod.Cat", "com.guangdianmao.inputmethod.Maomao"].contains(arguments[2])
else { exit(2) }
let id = arguments[2]
switch arguments[1] {
case "discover":
    let directory = NSHomeDirectory() + "/Library/Input Methods/"
    let names = ["GdmmIME.app", "gdmm.app", "广电猫猫输入法.app", "猫猫输入法.app", "Maomao.app"]
    let paths = names.map { directory + $0 }.filter { Bundle(path: $0)?.bundleIdentifier == id }
    guard paths.count == 1, let path = paths.first else { fail("未找到唯一的猫猫输入法应用") }
    let result = TISRegisterInputSource(URL(fileURLWithPath: path, isDirectory: true) as CFURL)
    guard result == noErr else { fail("无法登记 gdmm (\(result))") }
    for _ in 0..<30 {
        if registered(id) {
            print("系统已识别猫猫输入源 \(id)")
            exit(0)
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
    }
    fail("系统尚未正确识别猫猫输入源 \(id)")
case "verify":
    guard registered(id) else { fail("输入源缺失、重复或仍关联旧包。请保存文稿，退出登录后再登录。") }
case "state":
    print(enabled(id) == nil ? "disabled" : selectedID() == id ? "selected" : "enabled")
case "select":
    guard registered(id) else { fail("系统未唯一识别猫猫输入源 \(id)") }
    for _ in 0..<20 where enabled(id) == nil { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
    guard let source = enabled(id) else { fail("输入源未启用 \(id)") }
    selectSource(source, id: id)
case "disable":
    guard let source = enabled(id) else { exit(0) }
    if selectedID() == id {
        let alternatives = ["com.apple.keylayout.ABC", "com.apple.inputmethod.SCIM.ITABC", "com.apple.keylayout.US"]
        guard let fallback = alternatives.first(where: { enabled($0) != nil }), let alternative = enabled(fallback)
        else { fail("未找到可临时使用的系统键盘") }
        selectSource(alternative, id: fallback)
    }
    let result = TISDisableInputSource(source)
    guard result == noErr else { fail("无法停用 \(id) (\(result))") }
default:
    exit(2)
}
