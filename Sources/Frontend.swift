import AppKit
import InputMethodKit
import Carbon

// Squirrel's input controller and candidate panel share a single app delegate.
final class CatDelegate: NSObject, NSApplicationDelegate {
    let panel: SquirrelPanel? = SquirrelPanel(position: .zero)
    let config: SquirrelConfig? = SquirrelConfig()
    let suggestions: LocalSuggestions
    let candidateChoices: RecentCandidateChoices
    let contextModel: ContextModel
    let controllers = NSHashTable<SquirrelInputController>.weakObjects()
    private(set) var settings: CatSettings
    private let settingsURL: URL
    let skinsDirectory: URL
    private(set) var skins: [LoadedSkin] = []
    var activeSkin: LoadedSkin? {
        guard let id = settings.appearance.skinID else { return nil }
        return skins.first { $0.id == id }
    }
    lazy var library = PersonalLibrary(self)
    private lazy var libraryWindow = LibraryWindow(library: library)
    private(set) lazy var preferences = PreferencesWindow(settings: settings, skins: skins, onChange: { [weak self] in
        self?.updateSettings($0)
    }, onClear: { [weak self] in
        self?.panel?.inputController?.dismissPredictions()
        guard let self else { return }
        do {
            try self.library.edit { $0.pairs.removeAll() }
            try self.suggestions.replace([:])
        } catch { self.showWarning(error.localizedDescription) }
    })

    init(directory: URL) {
        contextModel = ContextModel(url: directory.appendingPathComponent("personal.json"))
        settingsURL = directory.appendingPathComponent("preferences.json")
        skinsDirectory = SkinStore.userSkinsDirectory(in: directory)
        skins = SkinStore.loadAll(userDirectory: skinsDirectory)
        settings = CatSettings.load(from: settingsURL)
        suggestions = LocalSuggestions(
            seedURL: Bundle.main.resourceURL!.appendingPathComponent("Predictions.tsv"),
            userURL: directory.appendingPathComponent("suggestions.json"))
        candidateChoices = RecentCandidateChoices(url: directory.appendingPathComponent("candidate-choices.json"))
        super.init()
    }

    func reloadSkins() {
        skins = SkinStore.loadAll(userDirectory: skinsDirectory)
        preferences.updateSkins(skins, settings: settings)
    }

    func importSkin(from url: URL) throws -> LoadedSkin {
        let skin = try SkinStore.importSkin(from: url, into: skinsDirectory)
        reloadSkins()
        var next = settings
        next.appearance.skinID = skin.id
        updateSettings(next)
        return skin
    }

    func removeSkin(id: String) throws {
        try SkinStore.removeSkin(id: id, in: skinsDirectory)
        reloadSkins()
        if settings.appearance.skinID == id {
            var next = settings
            next.appearance.skinID = nil
            updateSettings(next)
        }
    }

    func configure() -> Bool {
        guard let config, let panel, config.openBaseConfig() else { return false }
        if !settings.applyPageSize() { settings.pageSize = CatSettings().pageSize }
        panel.load(config: config, forDarkMode: false)
        panel.load(config: config, forDarkMode: true)
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = true
        panel.setAccessibilityLabel("猫猫输入法候选词")
        return true
    }

    func updateSettings(_ value: CatSettings) {
        guard value != settings else { return }
        panel?.inputController?.dismissPredictions()
        if value.pageSize != settings.pageSize && !value.applyPageSize() {
            preferences.reflect(settings)
            showWarning("候选词数量暂时无法更改。")
            return
        }
        let boundary = settings.privateMode != value.privateMode || settings.learningEnabled != value.learningEnabled
        if settings.inputScheme != value.inputScheme {
            for controller in controllers.allObjects { controller.finishInputScheme() }
            contextModel.resetPending()
        }
        settings = value
        if !value.contextual || !value.learnPredictions || !value.predictions {
            for controller in controllers.allObjects { controller.clearContext() }
            contextModel.resetPending()
        }
        if boundary {
            contextModel.resetPending()
            for controller in controllers.allObjects { controller.privacyChanged() }
        }
        preferences.reflect(value)
        do {
            try value.save(to: settingsURL)
        } catch {
            showWarning("设置已生效，但无法保存到本机。请检查本地存储空间和目录权限。")
        }
    }

    private func showWarning(_ message: String) {
        guard let window = preferences.window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: window)
    }

    @objc func showPreferences() {
        panel?.inputController?.dismissPredictions()
        preferences.onManage = { [weak self] in self?.libraryWindow.present() }
        preferences.onImportSkin = { [weak self] url in
            guard let self else { return }
            do { _ = try self.importSkin(from: url) }
            catch { self.showWarning(error.localizedDescription) }
        }
        preferences.onOpenSkins = { [weak self] in
            guard let self else { return }
            try? FileManager.default.createDirectory(at: self.skinsDirectory, withIntermediateDirectories: true)
            NSWorkspace.shared.open(self.skinsDirectory)
        }
        preferences.present()
    }

    func applicationWillTerminate(_ notification: Notification) {
        suggestions.flush()
        candidateChoices.flush()
        contextModel.flush()
    }

    func observeInputSource() {
        let changed = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(sourceChanged),
                                                            name: changed, object: nil)
        // The optional Finder launcher can only request the window. No settings
        // or input data are exchanged with the launcher.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(requestPreferences),
            name: Notification.Name("com.gdmm.inputmethod.gdmm.showPreferences"), object: nil)
    }

    @objc private func requestPreferences(_ notification: Notification) {
        showPreferences()
    }

    @objc private func sourceChanged(_ notification: Notification) {
        // Switching via Caps Lock and returning from ABC must re-enter Chinese.
        // This notification contains no typed text or keyboard events.
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return }
        let identifier = Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
        if identifier != Bundle.main.bundleIdentifier {
            panel?.inputController?.dismissPredictions()
            for controller in controllers.allObjects { controller.clearContext() }
            SquirrelInputController.resetDirectInput()
        }
    }
}

extension NSApplication {
    var squirrelAppDelegate: CatDelegate {
        delegate as! CatDelegate
    }
}

@_cdecl("RunInputMethod")
func runInputMethod(_ directory: UnsafePointer<CChar>) -> Int32 {
    let app = NSApplication.shared
    let delegate = CatDelegate(directory: URL(fileURLWithPath: String(cString: directory), isDirectory: true))
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    guard let connection = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String,
          let server = IMKServer(name: connection, bundleIdentifier: Bundle.main.bundleIdentifier),
          delegate.configure() else { return 1 }
    delegate.observeInputSource()
    if CommandLine.arguments.contains("--preferences") {
        DispatchQueue.main.async { delegate.showPreferences() }
    }
    withExtendedLifetime((server, delegate)) {
        app.run()
    }
    return 0
}
