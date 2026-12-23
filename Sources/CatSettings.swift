import AppKit

struct CandidateAppearance: Codable, Equatable {
    enum Palette: String, CaseIterable, Codable {
        case system, jade, indigo, rose

        var title: String {
            switch self {
            case .system: return "系统"
            case .jade: return "青玉"
            case .indigo: return "靛蓝"
            case .rose: return "蔷薇"
            }
        }

        var accent: NSColor {
            switch self {
            case .system: return .controlAccentColor
            case .jade: return NSColor(srgbRed: 0.01, green: 0.59, blue: 0.50, alpha: 1)
            case .indigo: return NSColor(srgbRed: 0.36, green: 0.38, blue: 0.98, alpha: 1)
            case .rose: return NSColor(srgbRed: 0.89, green: 0.25, blue: 0.42, alpha: 1)
            }
        }

        // Keep system text foreground colors for contrast in both appearances.
        var highlight: NSColor {
            if self == .system { return .selectedTextBackgroundColor }
            return NSColor(name: nil) { appearance in
                let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return self.accent.withAlphaComponent(dark ? 0.43 : 0.22)
            }
        }
    }

    enum Typeface: String, CaseIterable, Codable {
        case pingFang, medium, song

        var title: String {
            switch self {
            case .pingFang: return "苹方"
            case .medium: return "苹方 · 中黑"
            case .song: return "宋体"
            }
        }

        var name: String {
            switch self {
            case .pingFang: return "PingFangSC-Regular"
            case .medium: return "PingFangSC-Medium"
            case .song: return "STSongti-SC-Regular"
            }
        }
    }

    static let sizes = [14, 16, 18, 20, 22]
    var palette = Palette.system
    var typeface = Typeface.pingFang
    var pointSize = 16
    var animate = true

    var font: NSFont {
        NSFont(name: typeface.name, size: CGFloat(pointSize)) ?? .systemFont(ofSize: CGFloat(pointSize))
    }
    var labelFont: NSFont {
        .monospacedDigitSystemFont(ofSize: max(11, CGFloat(pointSize) - 4), weight: .medium)
    }
}

enum InputScheme: String, Codable, CaseIterable {
    case pinyin
    case wubi
    case mixed

    var title: String {
        switch self {
        case .pinyin: return "猫猫拼音"
        case .wubi: return "猫猫五笔"
        case .mixed: return "猫猫拼五混输"
        }
    }
}

struct CatSettings: Codable, Equatable {
    static let expandedRowRange = 2...8
    static let defaultExpandedRows = 5

    var pageSize: Int
    var predictions: Bool
    var learnPredictions: Bool
    var expandedRows: Int
    var privateMode: Bool
    var learningEnabled: Bool
    var contextual: Bool
    var correction: Bool
    var appearance: CandidateAppearance
    var inputScheme: InputScheme

    init(pageSize: Int = 5, predictions: Bool = true, learnPredictions: Bool = true,
         expandedRows: Int = CatSettings.defaultExpandedRows,
         privateMode: Bool = false, learningEnabled: Bool = true,
         contextual: Bool = true, correction: Bool = true,
         appearance: CandidateAppearance = CandidateAppearance(), inputScheme: InputScheme = .pinyin) {
        self.pageSize = pageSize
        self.predictions = predictions
        self.learnPredictions = learnPredictions
        self.expandedRows = Self.expandedRowRange.contains(expandedRows) ? expandedRows : Self.defaultExpandedRows
        self.privateMode = privateMode
        self.learningEnabled = learningEnabled
        self.contextual = contextual
        self.correction = correction
        self.appearance = appearance
        self.inputScheme = inputScheme
        if !CandidateAppearance.sizes.contains(appearance.pointSize) {
            self.appearance.pointSize = CandidateAppearance().pointSize
        }
    }

    private enum CodingKeys: String, CodingKey {
        case pageSize, predictions, learnPredictions, expandedRows
        case privateMode, learningEnabled, contextual, correction, appearance
        case inputScheme
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        self.init(pageSize: try values.decodeIfPresent(Int.self, forKey: .pageSize) ?? defaults.pageSize,
                  predictions: try values.decodeIfPresent(Bool.self, forKey: .predictions) ?? defaults.predictions,
                  learnPredictions: try values.decodeIfPresent(Bool.self, forKey: .learnPredictions) ?? defaults.learnPredictions,
                  expandedRows: try values.decodeIfPresent(Int.self, forKey: .expandedRows) ?? defaults.expandedRows,
                  privateMode: try values.decodeIfPresent(Bool.self, forKey: .privateMode) ?? defaults.privateMode,
                  learningEnabled: try values.decodeIfPresent(Bool.self, forKey: .learningEnabled) ?? defaults.learningEnabled,
                  contextual: try values.decodeIfPresent(Bool.self, forKey: .contextual) ?? defaults.contextual,
                  correction: try values.decodeIfPresent(Bool.self, forKey: .correction) ?? defaults.correction,
                  appearance: (try? values.decode(CandidateAppearance.self, forKey: .appearance)) ?? defaults.appearance,
                  inputScheme: (try? values.decode(InputScheme.self, forKey: .inputScheme)) ?? defaults.inputScheme)
    }

    static func load(from url: URL) -> CatSettings {
        guard let data = try? Data(contentsOf: url),
              var settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        if !(3...9).contains(settings.pageSize) { settings.pageSize = Self().pageSize }
        return settings
    }

    func save(to url: URL) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // The warm session keeps the shared schema in memory. Rime copies the
    // page size when a new session starts. Leave its signed YAML untouched.
    func applyPageSize() -> Bool {
        let api = rime_get_api_stdbool().pointee
        var config = RimeConfig()
        guard (3...9).contains(pageSize), api.schema_open("gdmm", &config) else { return false }
        defer { _ = api.config_close(&config) }
        return api.config_set_int(&config, "menu/page_size", Int32(pageSize))
    }
}
