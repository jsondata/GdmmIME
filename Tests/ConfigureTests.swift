import Foundation
import AppKit

private let profile = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
private let testDelegate = CatDelegate(directory: profile)

@_cdecl("ConfigureTestApp")
func configureTestApp() {
    NSApplication.shared.delegate = testDelegate
    precondition(testDelegate.configure(), "Unable to load Squirrel configuration")
    precondition(testDelegate.panel?.linear == true && testDelegate.panel?.inlinePreedit == true)
    testDelegate.panel?.alphaValue = 0
    precondition(testDelegate.settings == CatSettings())
    let file = profile.appendingPathComponent("preferences.json")
    try! Data(#"{"pageSize":7,"predictions":false,"learnPredictions":false}"#.utf8).write(to: file)
    precondition(CatSettings.load(from: file) == CatSettings(pageSize: 7, predictions: false, learnPredictions: false))
    try! Data(#"{"pageSize":7,"predictions":false,"expandedRows":99}"#.utf8).write(to: file)
    precondition(CatSettings.load(from: file) == CatSettings(pageSize: 7, predictions: false))
    try! CatSettings(pageSize: 100, predictions: false).save(to: file)
    precondition(CatSettings.load(from: file) == CatSettings(predictions: false))
    try! Data(#"{"privateMode":true,"appearance":{"palette":"unknown"}}"#.utf8).write(to: file)
    precondition(CatSettings.load(from: file) == CatSettings(privateMode: true))
    try! Data("invalid".utf8).write(to: file)
    precondition(CatSettings.load(from: file) == CatSettings())
    testPreferences()
    testStatusBadge()
    testSkins()
    testWideGrid()
}

private func testSkins() {
    let panel = testDelegate.panel!
    let original = testDelegate.settings
    defer {
        panel.hide()
        testDelegate.updateSettings(original)
    }
    precondition(testDelegate.skins.contains { $0.id == "cat-ear-cream" && !$0.overlays.isEmpty && $0.backgroundImage != nil },
                 "Missing built-in cat-ear-cream skin")
    precondition(testDelegate.skins.contains { $0.id == "cat-ear-dark" && !$0.overlays.isEmpty && $0.backgroundImage != nil },
                 "Missing built-in cat-ear-dark skin")
    // Measure plain panel height vs cat-ear skin height (must add topSpace for protruding ears).
    panel.position = NSRect(x: 200, y: 200, width: 1, height: 18)
    panel.rowStarts = []
    panel.numberedCandidates = 0..<2
    var plain = original
    plain.appearance.skinID = nil
    testDelegate.updateSettings(plain)
    panel.update(preedit: "", selRange: .empty, caretPos: 0, candidates: ["猫猫", "你好"], comments: ["", ""],
                 labels: [], highlighted: 0, page: 0, lastPage: true, update: true)
    let plainHeight = panel.frame.height
    var ear = original
    ear.appearance.skinID = "cat-ear-cream"
    testDelegate.updateSettings(ear)
    panel.update(preedit: "", selRange: .empty, caretPos: 0, candidates: ["猫猫", "你好"], comments: ["", ""],
                 labels: [], highlighted: 0, page: 0, lastPage: true, update: true)
    precondition(panel.frame.height >= plainHeight + 13, "Expected cat-ear skin to reserve topSpace, plain=\(plainHeight) ear=\(panel.frame.height)")
    // Test safe folder import + rejection of path traversal.
    let fm = FileManager.default
    let customDir = profile.appendingPathComponent("custom-skin-src", isDirectory: true)
    try! fm.createDirectory(at: customDir, withIntermediateDirectories: true)
    let manifest = ##"{"id":"test-imported","name":"测试皮肤","background":"#FFFFFF","highlight":"#FFE0B2","text":"#222222"}"##
    try! Data(manifest.utf8).write(to: customDir.appendingPathComponent("skin.json"))
    let imported = try! testDelegate.importSkin(from: customDir)
    precondition(imported.id == "test-imported" && testDelegate.activeSkin?.id == "test-imported")
    try! testDelegate.removeSkin(id: "test-imported")
    precondition(testDelegate.activeSkin == nil)
    let badDir = profile.appendingPathComponent("bad-skin-src", isDirectory: true)
    try! fm.createDirectory(at: badDir, withIntermediateDirectories: true)
    let badManifest = #"{"id":"bad","name":"Bad","backgroundImage":"../secret.png"}"#
    try! Data(badManifest.utf8).write(to: badDir.appendingPathComponent("skin.json"))
    var rejected = false
    do { _ = try SkinStore.importSkin(from: badDir, into: testDelegate.skinsDirectory) } catch { rejected = true }
    precondition(rejected, "Expected path traversal skin to be rejected")
    print("Skin engine passed: built-in cat-ear skins, topSpace, import/remove and traversal guard")
}

private func testStatusBadge() {
    let panel = testDelegate.panel!
    defer { panel.hide() }
    panel.position = NSRect(x: 200, y: 200, width: 1, height: 18)
    panel.updateStatus(long: "英文", short: "英")
    panel.update(preedit: "", selRange: .empty, caretPos: 0, candidates: [], comments: [],
                 labels: [], highlighted: 0, page: 0, lastPage: true, update: true)
    let width = panel.frame.width
    precondition(width > 20 && width < 48, "Expected compact status badge without paging offset, got \(width)")
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        precondition(panel.contentView?.layer?.animation(forKey: "statusFlip") != nil,
                     "Expected statusFlip animation on status badge")
    }
    print("Status badge passed: compact width \(width)pt, black/white, flip animation")
}

private func testWideGrid() {
    let panel = testDelegate.panel!
    let original = testDelegate.settings
    defer {
        panel.hide()
        panel.rowStarts = []
        panel.numberedCandidates = 0..<0
        testDelegate.updateSettings(original)
    }
    let long = String(repeating: "猫猫输入法", count: 12)
    let words = Array(repeating: long, count: 9) + ["中英混输", "AppKit", "输入法", "我", "English",
                                                   "你的", "你好", "短语", "苹果", "猫", "猫猫"]
    let hints = ["短语"] + Array(repeating: "", count: words.count - 1)
    for typeface in CandidateAppearance.Typeface.allCases {
        var settings = original
        settings.appearance = CandidateAppearance(typeface: typeface, pointSize: 22, animate: false)
        testDelegate.updateSettings(settings)
        panel.rowStarts = [9, 18]
        panel.numberedCandidates = 9..<18
        panel.update(preedit: "", selRange: .empty, caretPos: 0, candidates: words, comments: hints,
                     labels: [], highlighted: 9, page: 1, lastPage: false, update: true)
        precondition(columnPositions(active: 1, count: 9) != nil, "Long candidates broke grid layout")
        let width = NSScreen.screens.first { $0.frame.contains(panel.position.origin) }?.visibleFrame.width
        if let width { precondition(panel.frame.width <= width) }
    }
    print("Expanded grid passed: 9 columns, long phrases, 22 pt, all fonts and short last row")
}

private func testPreferences() {
    func views(_ view: NSView) -> [NSView] {
        [view] + ((view as? NSStackView)?.arrangedSubviews ?? view.subviews).flatMap(views)
    }
    func send(_ control: NSControl) {
        precondition(control.sendAction(control.action, to: control.target))
    }
    let file = profile.appendingPathComponent("preferences.json")
    let window = testDelegate.preferences.window!
    let content = window.contentView!
    let children = views(content)
    let schemes = children.compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "输入方案" }!
    for (index, scheme) in InputScheme.allCases.enumerated() {
        schemes.selectItem(at: index)
        send(schemes)
        precondition(testDelegate.settings.inputScheme == scheme && CatSettings.load(from: file).inputScheme == scheme)
    }
    schemes.selectItem(at: 0)
    send(schemes)
    let segments = children.compactMap { $0 as? NSSegmentedControl }
    let segment = segments.first { $0.accessibilityLabel() == "每行候选词数量" }!
    let expandedRows = segments.first { $0.accessibilityLabel() == "展开行数" }!
    let tabs = segments.first { $0.accessibilityLabel() == "设置分类" }!
    func page(_ index: Int) {
        tabs.selectedSegment = index
        send(tabs)
        content.layoutSubtreeIfNeeded()
        precondition(!views(content).contains { $0.hasAmbiguousLayout })
    }
    func toggle(_ name: String, to value: NSControl.StateValue) {
        let control = views(content).compactMap { $0 as? NSSwitch }.first { $0.accessibilityLabel() == name }!
        precondition(control.isEnabled)
        control.state = value
        send(control)
    }
    let reset = children.compactMap { $0 as? NSButton }.first { $0.title == "恢复默认设置" }!
    precondition(segment.selectedSegment == 2 && expandedRows.selectedSegment == 3 &&
                 !reset.isEnabled && tabs.selectedSegment == 0)
    for size in 3...9 {
        segment.selectedSegment = size - 3
        send(segment)
        content.layoutSubtreeIfNeeded()
        let preview = testDelegate.preferences.previewAttributedText().string
            .split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        precondition(preview == Array(1...size) && testDelegate.settings.pageSize == size,
                     "Expected \(size) preview entries, got \(preview), settings \(testDelegate.settings.pageSize)")
    }
    for count in CatSettings.expandedRowRange {
        expandedRows.selectedSegment = count - CatSettings.expandedRowRange.lowerBound
        send(expandedRows)
        precondition(testDelegate.settings.expandedRows == count && CatSettings.load(from: file).expandedRows == count)
    }
    toggle("上下文选词", to: .off)
    toggle("拼音纠错", to: .off)
    precondition(!testDelegate.settings.contextual && !testDelegate.settings.correction)
    page(1)
    let appearance = views(content).compactMap { $0 as? NSSegmentedControl }
    let palette = appearance.first { $0.accessibilityLabel() == "配色" }!
    let size = appearance.first { $0.accessibilityLabel() == "字号" }!
    let font = views(content).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "候选字体" }!
    palette.selectedSegment = 1
    send(palette)
    size.selectedSegment = 4
    send(size)
    font.selectItem(at: 2)
    send(font)
    toggle("淡入动画", to: .off)
    let expected = CandidateAppearance(palette: .jade, typeface: .song, pointSize: 22, animate: false)
    precondition(CatSettings.load(from: file).appearance == expected)
    let previewText = testDelegate.preferences.previewAttributedText()
    let catRange = (previewText.string as NSString).range(of: "猫")
    precondition(catRange.location != NSNotFound &&
                 previewText.attribute(.font, at: catRange.location, effectiveRange: nil) as? NSFont == expected.font)
    let panel = testDelegate.panel!
    panel.numberedCandidates = 0..<1
    panel.update(preedit: "", selRange: .empty, caretPos: 0, candidates: ["猫[comment]"], comments: ["联想"],
                 labels: [], highlighted: 0, page: 0, lastPage: true, update: true)
    let text = panel.contentView!.subviews.compactMap { $0 as? NSTextView }.first!.textContentStorage!.attributedString!
    precondition(text.string == "1 猫[comment] 联想" &&
                 text.attribute(.font, at: 2, effectiveRange: nil) as? NSFont == expected.font &&
                 text.attribute(.font, at: text.length - 1, effectiveRange: nil) as? NSFont == expected.commentFont)
    for (index, skin) in CandidateAppearance.Palette.allCases.enumerated() {
        palette.selectedSegment = index
        send(palette)
        precondition(CatSettings.load(from: file).appearance.palette == skin)
    }
    precondition(CandidateAppearance.Palette.allCases.count == 8)
    precondition(panel.contentView?.layer?.animation(forKey: "candidateFade") == nil)
    panel.hide()
    page(2)
    let switches = views(content).compactMap { $0 as? NSSwitch }
    let learning = switches.first { $0.accessibilityLabel() == "本地联想学习" }!
    let general = switches.first { $0.accessibilityLabel() == "本地自学习" }!
    let manage = views(content).compactMap { $0 as? NSButton }.first { $0.title == "管理个人词库…" }!
    var managed = false
    let previous = testDelegate.preferences.onManage
    testDelegate.preferences.onManage = { managed = true }
    send(manage)
    precondition(managed)
    testDelegate.preferences.onManage = previous
    toggle("无痕输入", to: .on)
    precondition(CatSettings.load(from: file).privateMode && !general.isEnabled && !learning.isEnabled)
    toggle("无痕输入", to: .off)
    precondition(general.isEnabled && general.state == .on && learning.isEnabled)
    toggle("本地自学习", to: .off)
    precondition(!testDelegate.settings.learningEnabled && !learning.isEnabled)
    toggle("本地自学习", to: .on)
    toggle("本地联想学习", to: .off)
    page(0)
    toggle("连续联想", to: .off)
    precondition(!learning.isEnabled && !testDelegate.settings.predictions && !testDelegate.settings.learnPredictions)
    toggle("连续联想", to: .on)
    precondition(learning.isEnabled && learning.state == .off)
    page(2)
    toggle("本地联想学习", to: .on)
    send(reset)
    precondition(testDelegate.settings == CatSettings() && expandedRows.selectedSegment == 3 &&
                 !reset.isEnabled && !window.isVisible)
    precondition(CatSettings.load(from: profile.appendingPathComponent("preferences.json")) == CatSettings())
    print("Local preferences: migration, panel typography, previews, privacy, vocabulary action and reset passed")
}

@_cdecl("ChangeSettings")
func changeSettings(_ size: Int32, _ predict: Int32, _ learn: Int32) {
    let updated = CatSettings(pageSize: Int(size), predictions: predict == 1, learnPredictions: learn == 1,
                              expandedRows: testDelegate.settings.expandedRows)
    testDelegate.updateSettings(updated)
    precondition(testDelegate.settings == updated)
    precondition(CatSettings.load(from: profile.appendingPathComponent("preferences.json")) == updated)
}

@_cdecl("ChangeExpandedRows")
func changeExpandedRows(_ count: Int32) {
    var updated = testDelegate.settings
    updated.expandedRows = Int(count)
    testDelegate.updateSettings(updated)
    precondition(CatSettings.load(from: profile.appendingPathComponent("preferences.json")) == updated)
}

@_cdecl("ResetLearning")
func resetLearning() {
    testDelegate.suggestions.clearLearned()
    precondition((try? profile.appendingPathComponent("suggestions.json").checkResourceIsReachable()) != true)
}

@_cdecl("PersistedChoiceIsDe")
func persistedChoiceIsDe() -> Int32 {
    testDelegate.candidateChoices.flush()
    let file = profile.appendingPathComponent("candidate-choices.json")
    let restored = RecentCandidateChoices(url: file)
    return restored.preferredID(for: "de") == RecentCandidateChoices.id("的") ? 1 : 0
}

@_cdecl("PanelVisible")
func panelVisible() -> Int32 {
    guard let panel = testDelegate.panel, panel.isVisible,
          panel.frame.width > 0, panel.frame.height > 0 else { return 0 }
    return 1
}

@_cdecl("PanelRowCount")
func panelRowCount() -> Int32 {
    guard let panel = testDelegate.panel, panel.isVisible else { return 0 }
    return Int32(panel.rowStarts.count + 1)
}

// Check the glyph positions produced by TextKit, independently of the tab stops
// requested by the panel. A short last page may have fewer than the usual labels.
private func columnPositions(active: Int, count: Int) -> [CGFloat]? {
    guard let panel = testDelegate.panel, panel.isVisible, !panel.rowStarts.isEmpty,
          let view = panel.contentView?.subviews.compactMap({ $0 as? SquirrelView }).first,
          (0...panel.rowStarts.count).contains(active), count > 0 else { return nil }
    guard let contents = view.textContentStorage.attributedString else { return nil }
    let text = contents.string as NSString
    let edges = [0] + panel.rowStarts.sorted() + [view.candidateRanges.count]
    guard edges[active + 1] - edges[active] == count else { return nil }
    view.textLayoutManager.ensureLayout(for: view.textLayoutManager.documentRange)
    var columns = [CGFloat]()
    var previousY = -CGFloat.infinity
    for row in 0..<(edges.count - 1) {
        var y: CGFloat?
        for i in edges[row]..<edges[row + 1] {
            let col = i - edges[row]
            let cell = view.candidateRanges[i]
            guard cell.location != NSNotFound, cell.upperBound <= text.length else { return nil }
            let tab = text.range(of: "\t", options: [], range: cell)
            guard tab.location != NSNotFound, tab.upperBound < cell.upperBound else {
                fputs("Missing label separator in candidate \(i): \(text.substring(with: cell))\n", stderr)
                return nil
            }
            let label = text.substring(with: NSRange(location: cell.location, length: tab.location - cell.location))
            let expected = row == active ? String(col + 1) : ""
            guard label.trimmingCharacters(in: .whitespaces) == expected,
                  let first = view.convert(range: text.rangeOfComposedCharacterSequence(at: tab.upperBound)),
                  let last = view.convert(range: text.rangeOfComposedCharacterSequence(at: cell.upperBound - 1)) else {
                fputs("Candidate \(i) on row \(row) has label '\(label)', expected '\(expected)'\n", stderr)
                return nil
            }
            let rect = view.contentRect(range: first)
            let end = view.contentRect(range: last)
            if row == 0 { columns.append(rect.minX) }
            let rowY = y ?? rect.midY
            guard columns.indices.contains(col), abs(rect.minX - columns[col]) <= 0.5,
                  rowY > previousY, abs(rect.midY - rowY) <= 1, abs(end.midY - rowY) <= 1 else {
                fputs("Grid misalignment at [\(row), \(col)] \(text.substring(with: cell)), first \(rect), last \(end), expected columns \(columns), y \(rowY), previous y \(previousY)\n", stderr)
                return nil
            }
            y = rowY
        }
        guard let y else { return nil }
        previousY = y
    }
    return columns
}

@_cdecl("PanelNumbersAreOnRow")
func panelNumbersAreOnRow(_ index: Int32, _ count: Int32) -> Int32 {
    columnPositions(active: Int(index), count: Int(count)) != nil ? 1 : 0
}

private var previousColumns = [CGFloat]()

@_cdecl("CheckExampleGrid")
func checkExampleGrid(_ input: UnsafePointer<CChar>, _ index: Int32, _ count: Int32) -> Int32 {
    let name = "\(String(cString: input))-\(index + 1)"
    if let path = ProcessInfo.processInfo.environment["GDMM_PANEL_PREVIEW"], !path.isEmpty,
       let content = testDelegate.panel?.contentView {
        // Draw this test's own view tree only. No window is ordered on screen.
        content.layoutSubtreeIfNeeded()
        guard let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return 0 }
        content.cacheDisplay(in: content.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else { return 0 }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
        } catch {
            fputs("Writing panel preview \(name) failed: \(error)\n", stderr)
            return 0
        }
    }
    guard let columns = columnPositions(active: Int(index), count: Int(count)) else { return 0 }
    print("Grid \(name) column positions \(columns)")
    if index == 1 { previousColumns = columns }
    return columns == previousColumns ? 1 : 0
}

@_cdecl("PanelHeight")
func panelHeight() -> Double {
    Double(testDelegate.panel?.frame.height ?? 0)
}

@_cdecl("SelectPanelCandidate")
func selectPanelCandidate(_ index: Int32) -> Int32 {
    testDelegate.panel?.inputController?.selectCandidate(Int(index)) == true ? 1 : 0
}

@_cdecl("SelectFirst")
func selectFirst() -> Int32 {
    testDelegate.panel?.inputController?.selectCandidate(0) == true ? 1 : 0
}

@_cdecl("SwitchAway")
func switchAway() {
    SquirrelInputController.resetDirectInput()
}

@_cdecl("SetPrivacy")
func setPrivacy(_ isPrivate: Int32, _ learning: Int32, _ correction: Int32) {
    var value = testDelegate.settings
    value.privateMode = isPrivate != 0
    value.learningEnabled = learning != 0
    value.correction = correction != 0
    testDelegate.updateSettings(value)
    precondition(testDelegate.settings == value)
}

@_cdecl("PrepareLibrary")
func prepareLibrary() {
    do {
        let library = testDelegate.library
        try library.clear()
        try library.edit { $0.shortcuts["gdmm"] = "广电猫猫" }
        let ui = LibraryWindow(library: library)
        let frame = ui.window!.contentView!.frame
        precondition(frame.width > 500 && frame.height > 350 && !ui.window!.isVisible)
    } catch { fatalError(error.localizedDescription) }
}

@_cdecl("CheckNoLearning")
func checkNoLearning() {
    let entries = try! testDelegate.library.entries()
    precondition(entries.isEmpty && testDelegate.contextModel.data.pairs.isEmpty)
    precondition(testDelegate.suggestions.snapshot.isEmpty && testDelegate.candidateChoices.snapshot.isEmpty)
}

@_cdecl("CheckArchive")
func checkArchive() {
    let library = testDelegate.library
    let url = profile.appendingPathComponent("archive.json")
    do {
        let entries = try library.entries()
        precondition(!entries.isEmpty && !library.personal.pairs.isEmpty)
        try library.backup(to: url)
        let archive = try library.read(from: url)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber
        precondition(mode.intValue == 0o600)
        let original = library.personal
        try library.remove(entries[0])
        try library.clear()
        let empty = try library.entries()
        precondition(empty.isEmpty && library.personal.pairs.isEmpty && library.personal.shortcuts == original.shortcuts)
        try library.edit { $0.shortcuts = [:] }
        try library.restore(archive)
        let restored = try library.entries()
        precondition(restored.map(\.word) == entries.map(\.word) && library.personal == original)
        var corrupt = archive
        corrupt.learned.context.shortcuts["\n"] = "wrong"
        do { try library.restore(corrupt); fatalError("bad archive restored") } catch {}
        precondition(library.personal == original)
        print("Personal library: guarded export, clear, restore, shortcut retention and invalid archive passed")
    } catch { fatalError("Personal archive: " + error.localizedDescription) }
}
