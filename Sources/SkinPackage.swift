import AppKit
import Foundation

struct SkinManifest: Codable, Equatable {
    struct Insets: Codable, Equatable {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
    }

    struct Overlay: Codable, Equatable {
        enum Anchor: String, Codable {
            case topLeft, topRight, topCenter, bottomLeft, bottomRight
        }
        var image: String
        var anchor: Anchor = .topLeft
        var width: CGFloat
        var height: CGFloat
        var offsetX: CGFloat = 0
        var offsetY: CGFloat = 0
    }

    var id: String
    var name: String
    var background: String = "#FFFFFF"
    var border: String = "#E0E0E0"
    var borderWidth: CGFloat = 1
    var cornerRadius: CGFloat = 10
    var highlight: String = "#D6EAFF"
    var text: String = "#1D1D1F"
    var highlightedText: String = "#1D1D1F"
    var label: String = "#86868B"
    var highlightedLabel: String = "#1D1D1F"
    var accent: String = "#007AFF"
    var backgroundImage: String?
    var capInsets: Insets?
    var overlays: [Overlay]?
    var topSpace: CGFloat?
    var rightSpace: CGFloat?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        background = try c.decodeIfPresent(String.self, forKey: .background) ?? "#FFFFFF"
        border = try c.decodeIfPresent(String.self, forKey: .border) ?? "#E0E0E0"
        borderWidth = try c.decodeIfPresent(CGFloat.self, forKey: .borderWidth) ?? 1
        cornerRadius = try c.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? 10
        highlight = try c.decodeIfPresent(String.self, forKey: .highlight) ?? "#D6EAFF"
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? "#1D1D1F"
        highlightedText = try c.decodeIfPresent(String.self, forKey: .highlightedText) ?? text
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? "#86868B"
        highlightedLabel = try c.decodeIfPresent(String.self, forKey: .highlightedLabel) ?? highlightedText
        accent = try c.decodeIfPresent(String.self, forKey: .accent) ?? "#007AFF"
        backgroundImage = try c.decodeIfPresent(String.self, forKey: .backgroundImage)
        capInsets = try c.decodeIfPresent(Insets.self, forKey: .capInsets)
        overlays = try c.decodeIfPresent([Overlay].self, forKey: .overlays)
        topSpace = try c.decodeIfPresent(CGFloat.self, forKey: .topSpace)
        rightSpace = try c.decodeIfPresent(CGFloat.self, forKey: .rightSpace)
    }

    var backgroundColor: NSColor { Self.color(background, fallback: .controlBackgroundColor) }
    var borderColor: NSColor { Self.color(border, fallback: .separatorColor) }
    var highlightColor: NSColor { Self.color(highlight, fallback: .selectedTextBackgroundColor) }
    var textColor: NSColor { Self.color(text, fallback: .labelColor) }
    var highlightedTextColor: NSColor { Self.color(highlightedText, fallback: .labelColor) }
    var labelColor: NSColor { Self.color(label, fallback: .secondaryLabelColor) }
    var highlightedLabelColor: NSColor { Self.color(highlightedLabel, fallback: .labelColor) }
    var accentColor: NSColor { Self.color(accent, fallback: .controlAccentColor) }

    var resolvedTopSpace: CGFloat {
        if let topSpace, topSpace >= 0, topSpace <= 48 { return topSpace }
        let overhang = (overlays ?? []).compactMap { overlay -> CGFloat? in
            guard overlay.offsetY < 0 else { return nil }
            return -overlay.offsetY
        }.max() ?? 0
        return min(48, overhang)
    }

    var resolvedRightSpace: CGFloat {
        min(120, max(0, rightSpace ?? 0))
    }

    static func color(_ hex: String, fallback: NSColor) -> NSColor {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6 || cleaned.count == 8, let value = UInt64(cleaned, radix: 16) else {
            return fallback
        }
        if cleaned.count == 6 {
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
                           green: CGFloat((value >> 8) & 0xff) / 255,
                           blue: CGFloat(value & 0xff) / 255,
                           alpha: 1)
        }
        return NSColor(srgbRed: CGFloat((value >> 24) & 0xff) / 255,
                       green: CGFloat((value >> 16) & 0xff) / 255,
                       blue: CGFloat((value >> 8) & 0xff) / 255,
                       alpha: CGFloat(value & 0xff) / 255)
    }
}

final class LoadedSkin: Equatable {
    let manifest: SkinManifest
    let directory: URL
    let isBuiltIn: Bool
    let backgroundImage: NSImage?
    let overlays: [(image: NSImage, overlay: SkinManifest.Overlay)]

    init(manifest: SkinManifest, directory: URL, isBuiltIn: Bool,
         backgroundImage: NSImage?, overlays: [(image: NSImage, overlay: SkinManifest.Overlay)]) {
        self.manifest = manifest
        self.directory = directory
        self.isBuiltIn = isBuiltIn
        self.backgroundImage = backgroundImage
        self.overlays = overlays
    }

    var id: String { manifest.id }
    var name: String { manifest.name }

    static func == (lhs: LoadedSkin, rhs: LoadedSkin) -> Bool {
        lhs.manifest == rhs.manifest && lhs.directory == rhs.directory && lhs.isBuiltIn == rhs.isBuiltIn
    }
}

enum SkinError: LocalizedError {
    case invalidPackage(String)
    case unsafePath(String)
    case imageTooLarge(String)
    case manifestTooLarge
    case archiveFailed

    var errorDescription: String? {
        switch self {
        case .invalidPackage(let msg): return "皮肤包无效：\(msg)"
        case .unsafePath(let name): return "皮肤包包含不安全的文件路径：\(name)"
        case .imageTooLarge(let name): return "图片文件过大或分辨率超出限制：\(name)"
        case .manifestTooLarge: return "skin.json 文件过大（上限 64 KB）。"
        case .archiveFailed: return "无法解压皮肤压缩包。"
        }
    }
}

enum SkinStore {
    private static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]
    private static let maxManifestBytes = 64 * 1024
    private static let maxImageBytes = 4 * 1024 * 1024
    private static let maxImageDimension: CGFloat = 2048

    static func userSkinsDirectory(in profile: URL) -> URL {
        profile.appendingPathComponent("Skins", isDirectory: true)
    }

    static func builtInSkinsDirectory() -> URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Skins", isDirectory: true)
    }

    static func loadAll(userDirectory: URL) -> [LoadedSkin] {
        var result = [LoadedSkin]()
        var seen = Set<String>()
        if let builtIn = builtInSkinsDirectory() {
            for skin in loadSkins(in: builtIn, isBuiltIn: true) where seen.insert(skin.id).inserted {
                result.append(skin)
            }
        }
        for skin in loadSkins(in: userDirectory, isBuiltIn: false) where seen.insert(skin.id).inserted {
            result.append(skin)
        }
        return result
    }

    private static func loadSkins(in root: URL, isBuiltIn: Bool) -> [LoadedSkin] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        return items.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            return try? loadSkin(at: url, isBuiltIn: isBuiltIn)
        }
    }

    static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 48 else { return false }
        return id.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
        }
    }

    private static func safeFileURL(in directory: URL, name: String) throws -> URL {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"),
              !name.contains("..") else { throw SkinError.unsafePath(name) }
        let ext = (name as NSString).pathExtension.lowercased()
        guard allowedExtensions.contains(ext) else { throw SkinError.invalidPackage("不支持的图片格式 \(name)") }
        let file = directory.appendingPathComponent(name)
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true else {
            throw SkinError.unsafePath(name)
        }
        if let size = values.fileSize, size > maxImageBytes {
            throw SkinError.imageTooLarge(name)
        }
        return file
    }

    private static func decodeImage(at url: URL, name: String) throws -> NSImage {
        let data = try Data(contentsOf: url)
        guard data.count <= maxImageBytes, let image = NSImage(data: data),
              image.size.width > 0, image.size.height > 0,
              image.size.width <= maxImageDimension, image.size.height <= maxImageDimension else {
            throw SkinError.imageTooLarge(name)
        }
        return image
    }

    static func loadSkin(at directory: URL, isBuiltIn: Bool) throws -> LoadedSkin {
        let manifestURL = directory.appendingPathComponent("skin.json")
        let attrs = try manifestURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attrs.isSymbolicLink != true, attrs.isRegularFile == true else {
            throw SkinError.invalidPackage("缺少 skin.json")
        }
        if let size = attrs.fileSize, size > maxManifestBytes {
            throw SkinError.manifestTooLarge
        }
        let data = try Data(contentsOf: manifestURL)
        guard data.count <= maxManifestBytes else { throw SkinError.manifestTooLarge }
        let manifest = try JSONDecoder().decode(SkinManifest.self, from: data)
        guard isValidID(manifest.id) else {
            throw SkinError.invalidPackage("皮肤 id 只能包含字母、数字、- 和 _")
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SkinError.invalidPackage("皮肤名称不能为空")
        }
        var bgImage: NSImage?
        if let name = manifest.backgroundImage, !name.isEmpty {
            let url = try safeFileURL(in: directory, name: name)
            bgImage = try decodeImage(at: url, name: name)
        }
        var loadedOverlays = [(image: NSImage, overlay: SkinManifest.Overlay)]()
        for overlay in (manifest.overlays ?? []).prefix(6) {
            let url = try safeFileURL(in: directory, name: overlay.image)
            let image = try decodeImage(at: url, name: overlay.image)
            if overlay.width > 0, overlay.height > 0, overlay.width <= 320, overlay.height <= 120 {
                loadedOverlays.append((image, overlay))
            }
        }
        return LoadedSkin(manifest: manifest, directory: directory, isBuiltIn: isBuiltIn,
                          backgroundImage: bgImage, overlays: loadedOverlays)
    }

    static func importSkin(from source: URL, into userDirectory: URL) throws -> LoadedSkin {
        let fm = FileManager.default
        let isDir = (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let staging = fm.temporaryDirectory.appendingPathComponent("gdmm-skin-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let root: URL
        if isDir {
            root = source
        } else {
            let ext = source.pathExtension.lowercased()
            guard ext == "zip" || ext == "gdmm-skin" else {
                throw SkinError.invalidPackage("请选择皮肤文件夹或 .zip / .gdmm-skin 文件")
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            proc.arguments = ["-x", "-k", source.path, staging.path]
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { throw SkinError.archiveFailed }
            if fm.fileExists(atPath: staging.appendingPathComponent("skin.json").path) {
                root = staging
            } else {
                let children = (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles])) ?? []
                guard let nested = children.first(where: {
                    fm.fileExists(atPath: $0.appendingPathComponent("skin.json").path)
                }) else {
                    throw SkinError.invalidPackage("压缩包内未找到 skin.json")
                }
                root = nested
            }
        }

        let validated = try loadSkin(at: root, isBuiltIn: false)
        try fm.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        let destination = userDirectory.appendingPathComponent(validated.id, isDirectory: true)
        let tempDest = userDirectory.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDest, withIntermediateDirectories: true)
        do {
            try fm.copyItem(at: root.appendingPathComponent("skin.json"),
                            to: tempDest.appendingPathComponent("skin.json"))
            var filesToCopy = Set<String>()
            if let bg = validated.manifest.backgroundImage, !bg.isEmpty { filesToCopy.insert(bg) }
            for item in validated.manifest.overlays ?? [] { filesToCopy.insert(item.image) }
            for fileName in filesToCopy {
                let src = try safeFileURL(in: root, name: fileName)
                try fm.copyItem(at: src, to: tempDest.appendingPathComponent(fileName))
            }
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: tempDest, to: destination)
        } catch {
            try? fm.removeItem(at: tempDest)
            throw error
        }
        return try loadSkin(at: destination, isBuiltIn: false)
    }

    static func removeSkin(id: String, in userDirectory: URL) throws {
        guard isValidID(id) else { return }
        let target = userDirectory.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
    }
}
