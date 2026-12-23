import AppKit
import UniformTypeIdentifiers

private final class LibraryPanel: NSPanel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, attachedSheet == nil {
            let selectors = ["a": "selectAll:", "c": "copy:", "v": "paste:", "x": "cut:"]
            if let key = event.charactersIgnoringModifiers, let selector = selectors[key],
               let editor = firstResponder as? NSTextView {
                return editor.tryToPerform(NSSelectorFromString(selector), with: nil)
            }
            if event.charactersIgnoringModifiers == "w" { performClose(nil); return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class LibraryWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate, NSSearchFieldDelegate {
    private enum Item {
        case shortcut(String, String)
        case learned(RimeLexicon.Entry)
        case pair(String, ContextModel.Pair)
        var columns: [String] {
            switch self {
            case .shortcut(let key, let value): return [value, key, "快捷短语"]
            case .learned(let entry):
                let count = entry.dictionary == RimeLexicon.wubiDictionary ? "五笔 · \(entry.count)" : String(entry.count)
                return [entry.word, entry.displayCode, count]
            case .pair(_, let pair): return [pair.word, "个人搭配", String(pair.count)]
            }
        }
    }
    private let library: PersonalLibrary
    private let tabs = NSSegmentedControl(labels: ["快捷短语", "学习词库", "联想用词"], trackingMode: .selectOne, target: nil, action: nil)
    private let search = NSSearchField()
    private let list = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private let code = NSTextField()
    private let text = NSTextField()
    private let editor = NSStackView()
    private let remove = NSButton(title: "删除所选…", target: nil, action: nil)
    private var items = [Item]()
    private var filtered = [Item]()
    private let info = NSTextField(wrappingLabelWithString: "")

    init(library: PersonalLibrary) {
        self.library = library
        let panel = LibraryPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel],
                                 backing: .buffered, defer: true)
        super.init(window: panel)
        panel.title = "猫猫输入法 · 个人词库"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(loadItems)
        tabs.setAccessibilityLabel("词库分类")
        search.placeholderString = "搜索词条或编码"
        search.delegate = self
        search.widthAnchor.constraint(equalToConstant: 192).isActive = true
        for (id, title, width) in [("0", "词条", 224), ("1", "编码", 200), ("2", "次数或类型", 110)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = CGFloat(width)
            list.addTableColumn(column)
        }
        list.usesAlternatingRowBackgroundColors = true
        list.rowHeight = 24
        list.dataSource = self
        list.delegate = self
        list.allowsMultipleSelection = false
        list.allowsColumnReordering = false
        list.style = .inset
        list.setAccessibilityLabel("个人词条")
        let scroll = NSScrollView()
        scroll.documentView = list
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: 255).isActive = true
        remove.target = self
        remove.action = #selector(deleteItem)
        remove.isEnabled = false
        status.textColor = .secondaryLabelColor
        code.placeholderString = "简码，如 gdmm"
        code.widthAnchor.constraint(equalToConstant: 154).isActive = true
        text.placeholderString = "上屏内容，如 广电猫猫"
        for field in [code, text] {
            field.setAccessibilityLabel(field.placeholderString)
            field.refusesFirstResponder = false
            field.usesSingleLineMode = true
            editor.addArrangedSubview(field)
        }
        editor.addArrangedSubview(button("保存短语", #selector(saveEntry)))
        editor.spacing = 10
        editor.heightAnchor.constraint(equalToConstant: 32).isActive = true
        info.font = .systemFont(ofSize: 12)
        info.textColor = .secondaryLabelColor
        info.preferredMaxLayoutWidth = 576
        let erase = button("清除所有学习记录…", #selector(eraseLearning))
        erase.contentTintColor = .systemRed
        let stack = NSStackView(views: [
            row([tabs, NSView(), search]), info, scroll,
            row([status, NSView(), button("刷新", #selector(loadItems)), remove]),
            editor, NSBox.separatorLine(),
            row([button("备份…", #selector(backup)), button("恢复…", #selector(restore)), NSView(), erase])
        ])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 18, right: 20)
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalToConstant: 576).isActive = true }
        updateInfo()
        panel.setContentSize(stack.fittingSize)
        panel.contentView = stack
        panel.center()
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        loadItems()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
    func windowWillClose(_ notification: Notification) {
        code.stringValue = ""
        text.stringValue = ""
        search.stringValue = ""
        items.removeAll()
        filtered.removeAll()
        list.reloadData()
    }
    private func row(_ views: [NSView]) -> NSStackView {
        let result = NSStackView(views: views)
        result.spacing = 10
        return result
    }
    private func button(_ title: String, _ selector: Selector) -> NSButton {
        NSButton(title: title, target: self, action: selector)
    }
    private func updateInfo() {
        let hints = [
            "用 1–32 个小写字母设置简码，输入后按空格上屏。选中已有短语即可修改。",
            "显示 Rime 学到的拼音、五笔和英文词条。",
            "同一搭配重复使用后记住后一个词。前一个词以摘要保存，仅在本机参与匹配。"
        ]
        info.stringValue = hints[tabs.selectedSegment]
        // Preserve the footprint across tabs so the table stays anchored.
        for control in editor.arrangedSubviews { control.isHidden = tabs.selectedSegment != 0 }
    }
    @objc private func loadItems() {
        updateInfo()
        items = []
        do {
            switch tabs.selectedSegment {
            case 0: items = library.personal.shortcuts.sorted { $0.key < $1.key }.map { .shortcut($0.key, $0.value) }
            case 1: items = try library.entries().map { .learned($0) }
            default: items = library.personal.pairs.sorted { $0.value.updated > $1.value.updated }.map { .pair($0.key, $0.value) }
            }
        } catch { show(error.localizedDescription) }
        filter()
    }
    func controlTextDidChange(_ obj: Notification) { filter() }
    private func filter() {
        let query = search.stringValue
        filtered = query.isEmpty ? items : items.filter { $0.columns.prefix(2).contains { $0.localizedCaseInsensitiveContains(query) } }
        list.deselectAll(nil)
        list.reloadData()
        status.stringValue = "共 \(filtered.count) 条"
        remove.isEnabled = false
    }
    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, let i = Int(column.identifier.rawValue), filtered.indices.contains(row) else { return nil }
        let field = (tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
        field.identifier = column.identifier
        field.stringValue = filtered[row].columns[i]
        field.toolTip = field.stringValue
        field.lineBreakMode = .byTruncatingTail
        return field
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        remove.isEnabled = filtered.indices.contains(list.selectedRow)
        if remove.isEnabled, case let .shortcut(key, value) = filtered[list.selectedRow] {
            code.stringValue = key
            text.stringValue = value
        }
    }
    private func show(_ message: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: window)
    }
    private func confirm(_ title: String, _ detail: String, _ action: String, perform: @escaping () throws -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] result in
            guard result == .alertSecondButtonReturn else { return }
            do {
                try perform()
                self?.text.stringValue = ""
                self?.code.stringValue = ""
                self?.search.stringValue = ""
                self?.loadItems()
            } catch { self?.show(error.localizedDescription) }
        }
    }
    @objc private func saveEntry() {
        let key = code.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let value = text.stringValue
        guard ContextModel.validShortcut(key, value) else {
            show("简码需为 1–32 个英文字母，短语需为 1–64 个字符，不能含换行或制表符。")
            return
        }
        if let existing = library.personal.shortcuts[key], existing != value {
            confirm("替换简码「\(key)」的短语？", "原内容为「\(existing)」。", "替换") { [library] in
                try library.edit { $0.shortcuts[key] = value }
            }
        } else {
            guard library.personal.shortcuts.count < 1000 || library.personal.shortcuts[key] != nil else {
                show("已达到 1000 条快捷短语的上限。"); return
            }
            do {
                try library.edit { $0.shortcuts[key] = value }
                code.stringValue = ""
                text.stringValue = ""
                search.stringValue = ""
                loadItems()
            } catch { show(error.localizedDescription) }
        }
    }
    @objc private func deleteItem() {
        guard filtered.indices.contains(list.selectedRow) else { return }
        let entry = filtered[list.selectedRow]
        confirm("删除「\(entry.columns[0])」？", "删除后无法撤销。", "删除") { [library] in
            switch entry {
            case .shortcut(let key, _): try library.edit { $0.shortcuts[key] = nil }
            case .pair(let key, _): try library.edit { $0.pairs[key] = nil }
            case .learned(let row): try library.remove(row)
            }
        }
    }
    @objc private func eraseLearning() {
        confirm("清除所有学习记录？", "删除拼音、五笔和英文用户词库、快速选词和联想记录。保留快捷短语和偏好设置。此操作无法撤销。", "清除") { [library] in
            try library.clear()
        }
    }
    @objc private func backup() {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "猫猫输入法个人词库.json"
        panel.message = "备份含个人词条及快捷短语，未经加密。请选择本机非同步目录。"
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            do {
                try self.library.backup(to: url)
                self.status.stringValue = "备份已保存"
            } catch { self.show(error.localizedDescription) }
        }
    }
    @objc private func restore() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            do {
                let data = try self.library.read(from: url)
                self.confirm("用备份替换现有个人词库？", "将恢复备份中的用户词频、快捷短语、选词偏好和联想记录。当前内容会被覆盖，建议先备份。", "恢复") { [library = self.library] in
                    try library.restore(data)
                }
            } catch { self.show(error.localizedDescription) }
        }
    }
}

private extension NSBox {
    static func separatorLine() -> NSBox {
        let line = NSBox()
        line.boxType = .separator
        return line
    }
}
