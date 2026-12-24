import AppKit

struct CandidateAppearance: Codable, Equatable {
    enum Palette: String, CaseIterable, Codable {
        case system, jade, indigo, rose, paper, obsidian, sakura, matcha

        var title: String {
            switch self {
            case .system: return "系统"
            case .jade: return "青玉"
            case .indigo: return "靛蓝"
            case .rose: return "蔷薇"
            case .paper: return "宣纸"
            case .obsidian: return "曜黑"
            case .sakura: return "樱粉"
            case .matcha: return "抹茶"
            }
        }

        private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        }

        private static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                    green: CGFloat((hex >> 8) & 0xff) / 255,
                    blue: CGFloat(hex & 0xff) / 255,
                    alpha: alpha)
        }

        var accent: NSColor {
            switch self {
            case .system: return .controlAccentColor
            case .jade: return Self.rgb(0x039680)
            case .indigo: return Self.rgb(0x5C61FA)
            case .rose: return Self.rgb(0xE3406B)
            case .paper: return Self.rgb(0xC9893B)
            case .obsidian: return Self.rgb(0x3B82F6)
            case .sakura: return Self.rgb(0xEB6B97)
            case .matcha: return Self.rgb(0x5E9E47)
            }
        }

        var background: NSColor {
            switch self {
            case .system: return .controlBackgroundColor
            case .jade: return Self.dynamic(light: Self.rgb(0xF2FBF9), dark: Self.rgb(0x10211E))
            case .indigo: return Self.dynamic(light: Self.rgb(0xF3F5FF), dark: Self.rgb(0x141729))
            case .rose: return Self.dynamic(light: Self.rgb(0xFFF4F7), dark: Self.rgb(0x241319))
            case .paper: return Self.dynamic(light: Self.rgb(0xFAF5EC), dark: Self.rgb(0x211B14))
            case .obsidian: return Self.rgb(0x161618)
            case .sakura: return Self.dynamic(light: Self.rgb(0xFFF5F8), dark: Self.rgb(0x26151C))
            case .matcha: return Self.dynamic(light: Self.rgb(0xF3F8F1), dark: Self.rgb(0x152014))
            }
        }

        var border: NSColor {
            switch self {
            case .system: return .separatorColor
            case .obsidian: return NSColor.white.withAlphaComponent(0.16)
            default: return accent.withAlphaComponent(0.32)
            }
        }

        var highlight: NSColor {
            switch self {
            case .system: return .selectedTextBackgroundColor
            case .obsidian: return accent.withAlphaComponent(0.88)
            default:
                return NSColor(name: nil) { appearance in
                    let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    return self.accent.withAlphaComponent(dark ? 0.43 : 0.22)
                }
            }
        }

        var text: NSColor {
            switch self {
            case .system: return .labelColor
            case .jade: return Self.dynamic(light: Self.rgb(0x133833), dark: Self.rgb(0xE2F5F1))
            case .indigo: return Self.dynamic(light: Self.rgb(0x1E234A), dark: Self.rgb(0xE7EAFF))
            case .rose: return Self.dynamic(light: Self.rgb(0x4A1B29), dark: Self.rgb(0xFFE6EE))
            case .paper: return Self.dynamic(light: Self.rgb(0x33291E), dark: Self.rgb(0xF2E9DB))
            case .obsidian: return Self.rgb(0xE5E5EA)
            case .sakura: return Self.dynamic(light: Self.rgb(0x522133), dark: Self.rgb(0xFFE6F0))
            case .matcha: return Self.dynamic(light: Self.rgb(0x243A1E), dark: Self.rgb(0xE3F0DF))
            }
        }

        var highlightedText: NSColor {
            switch self {
            case .obsidian: return .white
            default: return text
            }
        }

        var label: NSColor {
            switch self {
            case .system: return .secondaryLabelColor
            case .obsidian: return NSColor.white.withAlphaComponent(0.55)
            default: return text.withAlphaComponent(0.58)
            }
        }

        var highlightedLabel: NSColor {
            switch self {
            case .obsidian: return NSColor.white.withAlphaComponent(0.92)
            default: return highlightedText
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
    var skinID: String?

    var font: NSFont {
        NSFont(name: typeface.name, size: CGFloat(pointSize)) ?? .systemFont(ofSize: CGFloat(pointSize))
    }
    var labelFont: NSFont {
        .monospacedDigitSystemFont(ofSize: max(11, CGFloat(pointSize) - 4), weight: .medium)
    }
    var commentFont: NSFont {
        .systemFont(ofSize: max(9, CGFloat(pointSize) - 6), weight: .regular)
    }

    init(palette: Palette = .system, typeface: Typeface = .pingFang,
         pointSize: Int = 16, animate: Bool = true, skinID: String? = nil) {
        self.palette = palette
        self.typeface = typeface
        self.pointSize = pointSize
        self.animate = animate
        self.skinID = skinID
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
