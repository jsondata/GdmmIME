import AppKit
import UniformTypeIdentifiers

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

private final class PreviewStrip: NSStackView {
    var skinBackground: NSColor?
    var skinBorder: NSColor?
    var skinTopSpace: CGFloat = 0
    var skinOverlays: [(image: NSImage, overlay: SkinManifest.Overlay)] = []

    override func draw(_ dirtyRect: NSRect) {
        let bodyRect = NSRect(x: bounds.origin.x, y: bounds.origin.y,
                              width: bounds.width, height: max(1, bounds.height - skinTopSpace))
        if let skinBackground {
            let path = NSBezierPath(roundedRect: bodyRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
            skinBackground.setFill()
            path.fill()
            if let skinBorder {
                skinBorder.setStroke()
                path.stroke()
            }
        }
        for (image, ov) in skinOverlays {
            let drawW = ov.width * 0.88
            let drawH = ov.height * 0.88
            let x: CGFloat
            switch ov.anchor {
            case .topLeft: x = ov.offsetX
            case .topRight: x = bodyRect.width - drawW - ov.offsetX
            case .topCenter: x = (bodyRect.width - drawW) / 2 + ov.offsetX
            case .bottomLeft: x = ov.offsetX
            case .bottomRight: x = bodyRect.width - drawW - ov.offsetX
            }
            // Non-flipped coordinates: origin is bottom-left.
            let y: CGFloat
            switch ov.anchor {
            case .topLeft, .topRight, .topCenter:
                y = bodyRect.maxY - drawH - ov.offsetY * 0.88
            case .bottomLeft, .bottomRight:
                y = bodyRect.minY + ov.offsetY
            }
            image.draw(in: NSRect(x: x, y: y, width: drawW, height: drawH))
        }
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
    var onImportSkin: ((URL) -> Void)?
    var onOpenSkins: (() -> Void)?
    private var settings: CatSettings
    private var skins: [LoadedSkin]
    private let onChange: (CatSettings) -> Void
    private let onClear: () -> Void
    private let skinPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let importSkinButton = NSButton(title: "导入皮肤…", target: nil, action: nil)
    private let openSkinsButton = NSButton(title: "打开皮肤目录", target: nil, action: nil)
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
    private let previews = [PreviewStrip(), PreviewStrip()]
    private let tabs = NSSegmentedControl(labels: ["输入", "外观", "隐私与词库"],
                                         trackingMode: .selectOne, target: nil, action: nil)
    private let body = NSView()
    private var pages = [NSStackView]()
    private let manage = NSButton(title: "管理个人词库…", target: nil, action: nil)
    private let reset = NSButton(title: "恢复默认设置", target: nil, action: nil)
    private let clear = NSButton(title: "清除联想记录…", target: nil, action: nil)

    init(settings: CatSettings, skins: [LoadedSkin] = [], onChange: @escaping (CatSettings) -> Void, onClear: @escaping () -> Void) {
        self.settings = settings
        self.skins = skins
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

    func updateSkins(_ list: [LoadedSkin], settings value: CatSettings) {
        skins = list
        settings = value
        rebuildSkinPicker()
        refresh()
    }

    private func rebuildSkinPicker() {
        skinPicker.removeAllItems()
        skinPicker.addItem(withTitle: "纯色配色（上方选择）")
        for skin in skins {
            let suffix = skin.isBuiltIn ? "（内置）" : "（导入）"
            skinPicker.addItem(withTitle: skin.name + suffix)
        }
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
        skinPicker.setAccessibilityLabel("皮肤包")
        skinPicker.widthAnchor.constraint(equalToConstant: 196).isActive = true
        skinPicker.target = self
        skinPicker.action = #selector(changeSkin)
        importSkinButton.target = self
        importSkinButton.action = #selector(importSkin)
        openSkinsButton.target = self
        openSkinsButton.action = #selector(openSkinsFolder)
        rebuildSkinPicker()
        palette.setAccessibilityLabel("配色")
        pointSize.setAccessibilityLabel("字号")
        for control in [inputScheme, pageSizes, expandedRows, predictions, learning, privateMode, allLearning, contextual,
                        correction, animate, typeface, pointSize] as [NSControl] {
            control.target = self
            control.action = #selector(changeSettings)
        }
        palette.target = self
        palette.action = #selector(changePalette)
        pageSizes.setAccessibilityLabel("每行候选词数量")
        expandedRows.setAccessibilityLabel("展开行数")
        expandedRows.setAccessibilityHelp("按下方向键展开候选窗时，最多显示的行数。")
        for control in [pageSizes, expandedRows, pointSize] {
            let width = CGFloat(266 / control.segmentCount)
            for index in 0..<control.segmentCount { control.setWidth(width, forSegment: index) }
        }
        let paletteWidth = floor(488 / CGFloat(palette.segmentCount))
        for index in 0..<palette.segmentCount { palette.setWidth(paletteWidth, forSegment: index) }
        for preview in previews {
            preview.identifier = NSUserInterfaceItemIdentifier("candidatePreview")
            preview.spacing = 2
            preview.alignment = .centerY
            preview.edgeInsets = NSEdgeInsets(top: 3, left: 6, bottom: 3, right: 6)
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        }
        let skinSection = NSStackView(views: [label("皮肤", weight: .medium), palette])
        skinSection.orientation = .vertical
        skinSection.alignment = .leading
        skinSection.spacing = 8
        openSkinsButton.setContentHuggingPriority(.required, for: .horizontal)
        importSkinButton.setContentHuggingPriority(.required, for: .horizontal)
        let skinHint = label("支持文件夹、.zip 或 .gdmm-skin 皮肤包。", size: 12, color: .secondaryLabelColor)
        skinHint.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let skinActions = row([skinHint, NSView(), openSkinsButton, importSkinButton])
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
                    row([label("皮肤包", weight: .medium), NSView(), skinPicker]),
                    skinActions,
                    skinSection,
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
        if let skinID = style.skinID, let idx = skins.firstIndex(where: { $0.id == skinID }) {
            skinPicker.selectItem(at: idx + 1)
        } else {
            skinPicker.selectItem(at: 0)
        }
        palette.selectedSegment = CandidateAppearance.Palette.allCases.firstIndex(of: style.palette) ?? 0
        palette.selectedSegmentBezelColor = style.palette.accent
        typeface.selectItem(at: CandidateAppearance.Typeface.allCases.firstIndex(of: style.typeface) ?? 0)
        pointSize.selectedSegment = CandidateAppearance.sizes.firstIndex(of: style.pointSize) ?? 1
        animate.state = style.animate ? .on : .off
        reset.isEnabled = settings != CatSettings()
        for preview in previews { renderPreview(preview, style: style) }
    }

    private func renderPreview(_ preview: PreviewStrip, style: CandidateAppearance) {
        preview.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let customSkin = style.skinID.flatMap { id in skins.first { $0.id == id } }
        let palette = style.palette
        let bg = customSkin?.manifest.backgroundColor ?? palette.background
        let border = customSkin?.manifest.borderColor ?? palette.border
        let hl = customSkin?.manifest.highlightColor ?? palette.highlight
        let textColor = customSkin?.manifest.textColor ?? palette.text
        let hlTextColor = customSkin?.manifest.highlightedTextColor ?? palette.highlightedText
        let labelColor = customSkin?.manifest.labelColor ?? palette.label
        let hlLabelColor = customSkin?.manifest.highlightedLabelColor ?? palette.highlightedLabel
        let topSpace = customSkin?.manifest.resolvedTopSpace ?? 0
        preview.skinBackground = bg
        preview.skinBorder = border
        preview.skinTopSpace = topSpace
        preview.skinOverlays = customSkin?.overlays ?? []
        preview.edgeInsets = NSEdgeInsets(top: 3 + topSpace, left: 6, bottom: 3, right: 6)
        preview.needsDisplay = true
        let words = ["猫", "毛", "冒", "帽", "茂", "矛", "贸", "卯", "茅"]
        for (index, word) in words.prefix(settings.pageSize).enumerated() {
            let first = index == 0
            let number = label(String(index + 1), color: first ? hlLabelColor : labelColor)
            number.font = style.labelFont
            let text = label(word, color: first ? hlTextColor : textColor)
            text.font = style.font
            let item = PreviewItem(views: [number, text])
            item.alignment = .centerY
            item.spacing = 3
            item.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
            if first { item.highlight = hl }
            preview.addArrangedSubview(item)
        }
    }

    @objc private func changeSkin() {
        let index = skinPicker.indexOfSelectedItem
        if index <= 0 || !skins.indices.contains(index - 1) {
            settings.appearance.skinID = nil
        } else {
            settings.appearance.skinID = skins[index - 1].id
        }
        refresh()
        onChange(settings)
    }

    @objc private func importSkin() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.title = "导入皮肤包"
        panel.message = "请选择包含 skin.json 的皮肤文件夹，或 .zip / .gdmm-skin 压缩包。"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.zip, .folder]
        if let custom = UTType(filenameExtension: "gdmm-skin") { types.append(custom) }
        panel.allowedContentTypes = types
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.onImportSkin?(url)
        }
    }

    @objc private func openSkinsFolder() {
        onOpenSkins?()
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

    @objc private func changePalette() {
        settings.appearance.skinID = nil
        changeSettings()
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
