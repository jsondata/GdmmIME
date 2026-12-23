import AppKit

// The input method is an accessory app with no File menu to handle ⌘W.
private final class SettingsPanel: NSPanel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w", attachedSheet == nil {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class SettingsGroup: NSStackView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
    }
}

private final class SettingsContent: NSStackView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

private final class PreviewItem: NSStackView {
    var highlight: NSColor?

    override func draw(_ dirtyRect: NSRect) {
        guard let highlight else { return }
        highlight.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}

final class PreferencesWindow: NSWindowController {
    var onManage: (() -> Void)?
    private var settings: CatSettings
    private let onChange: (CatSettings) -> Void
    private let onClear: () -> Void
    private let inputScheme = NSPopUpButton(frame: .zero, pullsDown: false)
    private let pageSizes = NSSegmentedControl(labels: (3...9).map(String.init),
                                               trackingMode: .selectOne, target: nil, action: nil)
    private let expandedRows = NSSegmentedControl(labels: CatSettings.expandedRowRange.map(String.init),
                                                   trackingMode: .selectOne, target: nil, action: nil)
    private let predictions = NSSwitch()
    private let learning = NSSwitch()
    private let privateMode = NSSwitch()
    private let allLearning = NSSwitch()
    private let contextual = NSSwitch()
    private let correction = NSSwitch()
    private let animate = NSSwitch()
    private let palette = NSSegmentedControl(labels: CandidateAppearance.Palette.allCases.map { $0.title },
                                            trackingMode: .selectOne, target: nil, action: nil)
    private let typeface = NSPopUpButton(frame: .zero, pullsDown: false)
    private let pointSize = NSSegmentedControl(labels: CandidateAppearance.sizes.map(String.init),
                                              trackingMode: .selectOne, target: nil, action: nil)
    private let previews = [NSStackView(), NSStackView()]
    private let tabs = NSSegmentedControl(labels: ["输入", "外观", "隐私与词库"],
                                         trackingMode: .selectOne, target: nil, action: nil)
    private let body = NSView()
    private var pages = [NSStackView]()
    private let manage = NSButton(title: "管理个人词库…", target: nil, action: nil)
    private let reset = NSButton(title: "恢复默认设置", target: nil, action: nil)
    private let clear = NSButton(title: "清除联想记录…", target: nil, action: nil)

    init(settings: CatSettings, onChange: @escaping (CatSettings) -> Void, onClear: @escaping () -> Void) {
        self.settings = settings
        self.onChange = onChange
        self.onClear = onClear
        // A nonactivating panel lets the editor keep its place when preferences close.
        let panel = SettingsPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel],
                                  backing: .buffered, defer: true)
        super.init(window: panel)
        panel.title = "猫猫输入法偏好设置"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let content = makeContent()
        panel.setContentSize(content.fittingSize)
        panel.contentView = content
        panel.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func reflect(_ value: CatSettings) {
        settings = value
        refresh()
    }

    private func makeContent() -> NSView {
        let icon = NSImageView()
        if let url = Bundle.main.url(forResource: "Cat", withExtension: "pdf"), let image = NSImage(contentsOf: url) {
            image.isTemplate = true
            icon.image = image
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .systemBlue
        icon.widthAnchor.constraint(equalToConstant: 33).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
        reset.target = self
        reset.action = #selector(restoreDefaults)
        clear.target = self
        clear.action = #selector(confirmClear)
        manage.target = self
        manage.action = #selector(manageVocabulary)
        let heading = row([icon, label("猫猫输入法偏好设置", size: 19, weight: .semibold), NSView(), reset])

        tabs.setAccessibilityLabel("设置分类")
        tabs.target = self
        tabs.action = #selector(switchPage)
        tabs.selectedSegment = 0
        tabs.segmentStyle = .rounded
        for i in 0..<tabs.segmentCount { tabs.setWidth(128, forSegment: i) }
        let navigation = row([NSView(), tabs, NSView()])
        navigation.arrangedSubviews[0].widthAnchor.constraint(equalTo: navigation.arrangedSubviews[2].widthAnchor).isActive = true
        typeface.addItems(withTitles: CandidateAppearance.Typeface.allCases.map { $0.title })
        typeface.setAccessibilityLabel("候选字体")
        typeface.widthAnchor.constraint(equalToConstant: 164).isActive = true
        inputScheme.addItems(withTitles: InputScheme.allCases.map(\.title))
        inputScheme.setAccessibilityLabel("输入方案")
        palette.setAccessibilityLabel("配色")
        pointSize.setAccessibilityLabel("字号")
        for control in [inputScheme, pageSizes, expandedRows, predictions, learning, privateMode, allLearning, contextual,
                        correction, animate, palette, typeface, pointSize] as [NSControl] {
            control.target = self
            control.action = #selector(changeSettings)
        }
        pageSizes.setAccessibilityLabel("每行候选词数量")
        expandedRows.setAccessibilityLabel("展开行数")
        expandedRows.setAccessibilityHelp("按下方向键展开候选窗时，最多显示的行数。")
        for control in [pageSizes, expandedRows, palette, pointSize] {
            let width = CGFloat(266 / control.segmentCount)
            for index in 0..<control.segmentCount { control.setWidth(width, forSegment: index) }
        }
        for preview in previews {
            preview.identifier = NSUserInterfaceItemIdentifier("candidatePreview")
            preview.spacing = 2
            preview.alignment = .centerY
            preview.heightAnchor.constraint(equalToConstant: 42).isActive = true
        }
        pages = [
            page([
                group([
                    setting("输入方案", inputScheme),
                    setting("每行候选词", pageSizes),
                    row([previews[0], NSView()]),
                    setting("展开行数", expandedRows)
                ]),
                group([
                    option("上下文选词", control: contextual, detail: "在拼音方案中根据刚输入的内容调整同音词顺序。"),
                    option("拼音纠错", control: correction, detail: "拼音漏字母或顺序颠倒时，提供纠错候选。"),
                    option("连续联想", control: predictions, detail: "上屏后提示下一个词，按 Esc 收起。")
                ])
            ]),
            page([
                group([row([previews[1], NSView()])]),
                group([
                    setting("配色", palette),
                    setting("候选字体", typeface),
                    setting("字号", pointSize),
                    option("淡入动画", control: animate, detail: "开启系统「减弱动态效果」后自动停用。")
                ])
            ]),
            page([
                group([
                    option("无痕输入", control: privateMode, detail: "不使用个人学习记录，也不学习本次输入。"),
                    option("本地自学习", control: allLearning, detail: "关闭后暂停学习和 Rime 个人词频，保留快捷短语和联想偏好。"),
                    option("本地联想学习", control: learning, detail: "使用连续联想时，优先显示常选的词语搭配。")
                ]),
                group([
                    row([label("自定义短语、备份和恢复", weight: .medium), NSView(), manage]),
                    row([label("只清除联想记录，保留个人词库。", size: 12, color: .secondaryLabelColor), NSView(), clear])
                ])
            ])
        ]
        refresh()
        body.heightAnchor.constraint(equalToConstant: ceil(pages.map { $0.fittingSize.height }.max() ?? 0)).isActive = true
        switchPage()
        let shortcuts = row([
            shortcut("左 Shift", "切换中英"), shortcut("空格", "选词"),
            shortcut("回车", "原样上屏"), shortcut("↑ / ↓", "换行选词")
        ])
        shortcuts.distribution = .equalSpacing
        let content = SettingsContent(views: [heading, navigation, body, shortcuts])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 16
        content.edgeInsets = NSEdgeInsets(top: 10, left: 24, bottom: 22, right: 24)
        for section in content.arrangedSubviews {
            section.widthAnchor.constraint(equalToConstant: 520).isActive = true
        }
        return content
    }

    @objc private func switchPage() {
        guard pages.indices.contains(tabs.selectedSegment) else { return }
        body.subviews.forEach { $0.removeFromSuperview() }
        let selected = pages[tabs.selectedSegment]
        body.addSubview(selected)
        selected.topAnchor.constraint(equalTo: body.topAnchor).isActive = true
        selected.leadingAnchor.constraint(equalTo: body.leadingAnchor).isActive = true
    }

    private func page(_ groups: [NSStackView]) -> NSStackView {
        let stack = NSStackView(views: groups)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.spacing = 14
        for group in groups {
            group.widthAnchor.constraint(equalToConstant: 520).isActive = true
        }
        return stack
    }

    private func setting(_ title: String, _ control: NSControl) -> NSStackView {
        row([label(title, weight: .medium), NSView(), control])
    }

    private func group(_ rows: [NSView]) -> NSStackView {
        let stack = SettingsGroup()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.spacing = 12
        for item in rows {
            if !stack.arrangedSubviews.isEmpty {
                let line = NSBox()
                line.boxType = .separator
                stack.addArrangedSubview(line)
            }
            stack.addArrangedSubview(item)
        }
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        return stack
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        return field
    }

    private func option(_ title: String, control: NSSwitch, detail: String) -> NSStackView {
        control.setAccessibilityLabel(title)
        control.setAccessibilityHelp(detail)
        let explanation = label(detail, size: 12, color: .secondaryLabelColor)
        explanation.usesSingleLineMode = false
        explanation.maximumNumberOfLines = 0
        explanation.lineBreakMode = .byWordWrapping
        explanation.preferredMaxLayoutWidth = 390
        let copy = NSStackView(views: [label(title, weight: .medium), explanation])
        copy.orientation = .vertical
        copy.alignment = .leading
        copy.spacing = 4
        return row([copy, NSView(), control])
    }

    private func shortcut(_ key: String, _ action: String) -> NSView {
        let labels = row([label(key, size: 12, weight: .semibold), label(action, size: 12, color: .secondaryLabelColor)])
        labels.setHuggingPriority(.required, for: .horizontal)
        return labels
    }

    private func refresh() {
        inputScheme.selectItem(at: InputScheme.allCases.firstIndex(of: settings.inputScheme) ?? 0)
        pageSizes.selectedSegment = settings.pageSize - 3
        expandedRows.selectedSegment = settings.expandedRows - CatSettings.expandedRowRange.lowerBound
        predictions.state = settings.predictions ? .on : .off
        privateMode.state = settings.privateMode ? .on : .off
        allLearning.isEnabled = !settings.privateMode
        allLearning.state = settings.learningEnabled && !settings.privateMode ? .on : .off
        contextual.state = settings.contextual ? .on : .off
        contextual.isEnabled = settings.inputScheme == .pinyin
        correction.state = settings.correction ? .on : .off
        correction.isEnabled = settings.inputScheme != .wubi
        learning.state = settings.learnPredictions ? .on : .off
        learning.isEnabled = settings.predictions && settings.learningEnabled && !settings.privateMode
        let style = settings.appearance
        palette.selectedSegment = CandidateAppearance.Palette.allCases.firstIndex(of: style.palette) ?? 0
        palette.selectedSegmentBezelColor = style.palette.accent
        typeface.selectItem(at: CandidateAppearance.Typeface.allCases.firstIndex(of: style.typeface) ?? 0)
        pointSize.selectedSegment = CandidateAppearance.sizes.firstIndex(of: style.pointSize) ?? 1
        animate.state = style.animate ? .on : .off
        reset.isEnabled = settings != CatSettings()
        for preview in previews { renderPreview(preview, style: style) }
    }

    private func renderPreview(_ preview: NSStackView, style: CandidateAppearance) {
        preview.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let words = ["猫", "毛", "冒", "帽", "茂", "矛", "贸", "卯", "茅"]
        for (index, word) in words.prefix(settings.pageSize).enumerated() {
            let first = index == 0
            let number = label(String(index + 1), color: first ? .labelColor : .secondaryLabelColor)
            number.font = style.labelFont
            let text = label(word)
            text.font = style.font
            let item = PreviewItem(views: [number, text])
            item.alignment = .centerY
            item.spacing = 3
            item.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
            if first { item.highlight = style.palette.highlight }
            preview.addArrangedSubview(item)
        }
    }

    @objc private func changeSettings() {
        settings.inputScheme = InputScheme.allCases[inputScheme.indexOfSelectedItem]
        settings.pageSize = pageSizes.selectedSegment + 3
        settings.expandedRows = expandedRows.selectedSegment + CatSettings.expandedRowRange.lowerBound
        settings.predictions = predictions.state == .on
        settings.learnPredictions = learning.state == .on
        if allLearning.isEnabled { settings.learningEnabled = allLearning.state == .on }
        settings.privateMode = privateMode.state == .on
        settings.contextual = contextual.state == .on
        settings.correction = correction.state == .on
        settings.appearance.palette = CandidateAppearance.Palette.allCases[palette.selectedSegment]
        settings.appearance.typeface = CandidateAppearance.Typeface.allCases[typeface.indexOfSelectedItem]
        settings.appearance.pointSize = CandidateAppearance.sizes[pointSize.selectedSegment]
        settings.appearance.animate = animate.state == .on
        refresh()
        onChange(settings)
    }

    @objc private func restoreDefaults() {
        if settings.privateMode || !settings.learningEnabled || !settings.learnPredictions {
            guard let window else { return }
            let alert = NSAlert()
            alert.messageText = "恢复默认设置？"
            alert.informativeText = "将关闭无痕输入并开启本地学习。已有词库和学习记录将保留。"
            alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "恢复默认设置")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertSecondButtonReturn { self?.resetConfirmed() }
            }
            return
        }
        resetConfirmed()
    }

    private func resetConfirmed() {
        settings = CatSettings()
        refresh()
        onChange(settings)
    }

    @objc private func manageVocabulary() {
        onManage?()
    }

    @objc private func confirmClear() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "清除本地联想记录？"
        alert.informativeText = "这会永久删除猫猫学到的词语搭配。Rime 用户词库和选词习惯将保留。"
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "清除记录").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn { self?.onClear() }
        }
    }
}
