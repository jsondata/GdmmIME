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

/// Renders the live preview using an offscreen SquirrelView + NSTextView container
/// identical to SquirrelPanel, then draws the snapshot cleanly inside PreferencesWindow
/// without leaking CALayers or TextKit layout constraints into the settings window.
private final class RealCandidatePreview: NSView {
    private let container = NSView(frame: .zero)
    private let squirrelView = SquirrelView(frame: .zero)
    private var loadedConfig = false
    private var snapshot: NSImage?
    private(set) var renderedText = NSAttributedString()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layer?.masksToBounds = false
        container.addSubview(squirrelView)
        container.addSubview(squirrelView.textView)
        heightAnchor.constraint(equalToConstant: 86).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let snapshot else { return }
        snapshot.draw(in: NSRect(origin: .zero, size: snapshot.size),
                      from: .zero, operation: .sourceOver, fraction: 1)
    }

    private func ensureThemeLoaded() {
        guard !loadedConfig, let config = NSApp.squirrelAppDelegate.config else { return }
        squirrelView.lightTheme = SquirrelTheme()
        squirrelView.lightTheme.load(config: config, dark: false)
        squirrelView.darkTheme = SquirrelTheme()
        squirrelView.darkTheme.load(config: config, dark: true)
        loadedConfig = true
    }

    func render(pageSize: Int, style: CandidateAppearance, customSkin: LoadedSkin?) {
        ensureThemeLoaded()
        squirrelView.activeSkin = customSkin
        let topSpace = customSkin?.manifest.resolvedTopSpace ?? 0
        let rightSpace = customSkin?.manifest.resolvedRightSpace ?? 0
        squirrelView.skinTopSpace = topSpace
        squirrelView.skinRightSpace = rightSpace
        let candidateFont = style.font
        let numberFont = style.labelFont
        let palette = style.palette

        if let custom = customSkin {
            squirrelView.pagingTintColor = custom.manifest.textColor
            for theme in [squirrelView.lightTheme, squirrelView.darkTheme] {
                theme.highlightedBackColor = custom.manifest.highlightColor
                theme.backgroundColor = custom.manifest.backgroundColor
                theme.borderColor = custom.manifest.borderColor
            }
        } else {
            squirrelView.pagingTintColor = palette.text
            for theme in [squirrelView.lightTheme, squirrelView.darkTheme] {
                theme.highlightedBackColor = palette.highlight
                theme.backgroundColor = palette.background
                theme.borderColor = palette.border
            }
        }

        let theme = squirrelView.currentTheme
        let words = Array(["猫", "毛", "冒", "帽", "茂", "矛", "贸", "卯", "茅"].prefix(pageSize))
        let text = NSMutableAttributedString()
        var candidateRanges = [NSRange]()
        for (i, word) in words.enumerated() {
            var attrs = i == 0 ? theme.highlightedAttrs : theme.attrs
            var labelAttrs = i == 0 ? theme.labelHighlightedAttrs : theme.labelAttrs
            attrs[.font] = candidateFont
            attrs[.foregroundColor] = i == 0
                ? (customSkin?.manifest.highlightedTextColor ?? palette.highlightedText)
                : (customSkin?.manifest.textColor ?? palette.text)
            labelAttrs[.font] = numberFont
            labelAttrs[.foregroundColor] = i == 0
                ? (customSkin?.manifest.highlightedLabelColor ?? palette.highlightedLabel)
                : (customSkin?.manifest.labelColor ?? palette.label)

            let line = NSMutableAttributedString()
            line.append(NSAttributedString(string: "\(i + 1) ", attributes: labelAttrs))
            line.append(NSAttributedString(string: word, attributes: attrs))

            let lineSeparator = NSAttributedString(string: "  ", attributes: attrs)
            if i > 0 { text.append(lineSeparator) }
            squirrelView.separatorWidth = lineSeparator.boundingRect(with: .zero).width

            let pStyle = (i == 0 ? theme.firstParagraphStyle : theme.paragraphStyle).mutableCopy() as! NSMutableParagraphStyle
            pStyle.paragraphSpacingBefore -= theme.linespace
            pStyle.lineSpacing = theme.linespace
            line.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: 0, length: line.length))

            candidateRanges.append(NSRange(location: text.length, length: line.length))
            text.append(line)
        }

        renderedText = text
        squirrelView.textView.textContentStorage?.attributedString = text
        squirrelView.textView.setLayoutOrientation(.horizontal)
        squirrelView.textContainer.size = NSSize(width: 488 - theme.edgeInset.width * 2 - theme.pagingOffset, height: 120)
        squirrelView.drawView(candidateRanges: candidateRanges, hilightedIndex: 0,
                              preeditRange: .empty, highlightedPreeditRange: .empty,
                              canPageUp: false, canPageDown: true)

        let contentRect = squirrelView.contentRect
        let panelWidth = min(488, ceil(contentRect.width + theme.edgeInset.width * 2 + theme.pagingOffset + rightSpace))
        let bodyHeight = ceil(contentRect.height + theme.edgeInset.height * 2)
        let totalHeight = bodyHeight + topSpace
        let size = NSSize(width: panelWidth, height: totalHeight)
        container.frame = NSRect(origin: .zero, size: size)
        squirrelView.frame = NSRect(origin: .zero, size: size)
        squirrelView.textView.frame = NSRect(x: 0, y: 0, width: max(0, panelWidth - theme.pagingOffset - rightSpace), height: bodyHeight)
        squirrelView.textView.textContainerInset = theme.edgeInset
        container.layoutSubtreeIfNeeded()
        squirrelView.displayIfNeeded()

        if let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) {
            container.cacheDisplay(in: container.bounds, to: rep)
            let image = NSImage(size: size)
            image.addRepresentation(rep)
            snapshot = image
        }
        needsDisplay = true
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
    private let previews = [RealCandidatePreview(), RealCandidatePreview()]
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
                    previews[0],
                    setting("展开行数", expandedRows)
                ]),
                group([
                    option("上下文选词", control: contextual, detail: "在拼音方案中根据刚输入的内容调整同音词顺序。"),
                    option("拼音纠错", control: correction, detail: "拼音漏字母或顺序颠倒时，提供纠错候选。"),
                    option("连续联想", control: predictions, detail: "上屏后提示下一个词，按 Esc 收起。")
                ])
            ]),
            page([
                group([previews[1]]),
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

    func previewAttributedText() -> NSAttributedString {
        previews[0].renderedText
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

    private func renderPreview(_ preview: RealCandidatePreview, style: CandidateAppearance) {
        let customSkin = style.skinID.flatMap { id in skins.first { $0.id == id } }
        preview.render(pageSize: settings.pageSize, style: style, customSkin: customSkin)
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
