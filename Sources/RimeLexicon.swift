import Foundation

@_silgen_name("GdmmLexiconProfile") private func currentProfile(_ path: UnsafeMutablePointer<CChar>, _ size: Int) -> Int32
@_silgen_name("GdmmLexiconBegin") private func enterMaintenance(_ scratch: UnsafePointer<CChar>) -> Int32
@_silgen_name("GdmmLexiconSnapshot") private func takeSnapshot(_ name: UnsafePointer<CChar>, _ check: UnsafePointer<CChar>) -> Int32
@_silgen_name("GdmmLexiconRestore") private func restoreSnapshot(_ path: UnsafePointer<CChar>) -> Int32
@_silgen_name("GdmmLexiconEnd") private func exitMaintenance(_ profile: UnsafePointer<CChar>) -> Int32

/// Call on the main thread with the input controllers detached. Levers needs
/// exclusive access. Reapply settings after the warm Rime session is recreated.
enum RimeLexicon {
    struct Entry: Codable {
        let dictionary: String
        let word: String
        let code: String
        let count: Int
        fileprivate let weight: Double
        fileprivate let tick: Int
        fileprivate var key: String { code + "\t" + word }
        var displayCode: String {
            let prefix = RimeLexicon.encodedPhrasePrefix
            guard dictionary == RimeLexicon.wubiDictionary, code.hasPrefix(prefix) else { return code }
            return String(code.dropFirst(prefix.count))
        }
    }

    private struct Snapshot: Codable {
        var tick = 0
        var entries = [Entry]()
    }

    private enum Failure: String, LocalizedError {
        case invalid = "词库格式无效，文件内容可能损坏。"
        case busy = "词库暂时不可用，请稍后重试。"
        case mismatch = "词库校验失败，未应用更改。"
        case restart = "输入法重载失败，请重新登录后再试。"
        case rollback = "未能自动还原词库。原词库仍保存在本地词库目录的隐藏备份中。"
        var errorDescription: String? { rawValue }
    }

    static let wubiDictionary = "gdmm_wubi"
    // librime's table encoder marks provisional Wubi phrases with a fixed key prefix.
    private static let encodedPhrasePrefix = "\u{7f}enc\u{1f}"
    private static let legacyNames = ["guangdian_cat", "guangdian_cat_english"]
    private static let names = legacyNames + [wubiDictionary]
    private static let files = Foundation.FileManager.default
    private static let limit = 32 * 1024 * 1024
    #if LEXICON_TEST
    static var failAfterFirstSwap = false
    #endif

    static func export() throws -> [String: Data] {
        try maintain { live, scratch in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            var result = [String: Data]()
            for name in names {
                let snapshot = try readCurrent(name, from: live, in: scratch)
                let data = try encoder.encode(snapshot)
                guard data.count <= limit else { throw Failure.invalid }
                result[name] = data
            }
            return (result, [])
        }
    }

    static func validate(_ data: [String: Data]) throws {
        _ = try decode(data)
    }

    static func entries(in data: [String: Data]) throws -> [Entry] {
        try decode(data).values.flatMap(\.entries).filter { $0.count >= 0 }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.word != $1.word { return $0.word < $1.word }
            return $0.code < $1.code
        }
    }

    static func remove(_ entry: Entry) throws {
        let name = entry.dictionary
        guard names.contains(name) else { throw Failure.invalid }
        // Read fresh data so a selection made after opening the window survives.
        try maintain { live, scratch in
            var current = try readCurrent(name, from: live, in: scratch)
            guard let index = current.entries.firstIndex(where: { $0.key == entry.key }) else { return ((), []) }
            current.entries.remove(at: index)
            try files.removeItem(at: database(name, in: scratch))
            try prepare(current, named: name, in: scratch)
            return ((), [name])
        }
    }

    static func replace(_ data: [String: Data]) throws {
        try install(decode(data))
    }

    static func clear() throws {
        try install(Dictionary(uniqueKeysWithValues: names.map { ($0, Snapshot()) }))
    }

    private static func install(_ snapshots: [String: Snapshot]) throws {
        try maintain { _, scratch in
            var changed = [String]()
            for name in names {
                guard let snapshot = snapshots[name] else { continue }
                try prepare(snapshot, named: name, in: scratch)
                changed.append(name)
            }
            return ((), changed)
        }
    }

    private static func decode(_ data: [String: Data]) throws -> [String: Snapshot] {
        let keys = Set(data.keys)
        guard keys == Set(names) || keys == Set(legacyNames) else { throw Failure.invalid }
        var result = [String: Snapshot]()
        for (name, bytes) in data {
            guard bytes.count <= limit else { throw Failure.invalid }
            let records = try JSONDecoder().decode(Snapshot.self, from: bytes)
            try check(records, for: name)
            result[name] = records
        }
        return result
    }

    private static func check(_ snapshot: Snapshot, for name: String) throws {
        func safe(_ field: String) -> Bool {
            (1...4096).contains(field.utf8.count) && field.utf8.allSatisfy { $0 >= 32 && $0 != 127 }
        }
        var keys = Set<String>()
        guard (0...Int(Int32.max)).contains(snapshot.tick), snapshot.entries.count <= 200_000 else {
            throw Failure.invalid
        }
        for row in snapshot.entries {
            let displayCode = row.displayCode
            guard row.dictionary == name, safe(row.word), safe(displayCode),
                  !displayCode.hasPrefix("#"), !displayCode.hasSuffix(" "),
                  (-2_000_000_000...2_000_000_000).contains(row.count),
                  (0...10000).contains(row.weight), (0...snapshot.tick).contains(row.tick),
                  keys.insert(row.key).inserted else { throw Failure.invalid }
        }
    }

    private static func database(_ name: String, in directory: URL) -> URL {
        directory.appendingPathComponent(name + ".userdb", isDirectory: true)
    }

    private static func readCurrent(_ name: String, from live: URL, in scratch: URL) throws -> Snapshot {
        let source = database(name, in: live)
        guard files.fileExists(atPath: source.path) else { return Snapshot() }
        try files.copyItem(at: source, to: database(name, in: scratch))
        return try readSnapshot(name, in: scratch)
    }

    private static func readSnapshot(_ name: String, in scratch: URL) throws -> Snapshot {
        let path = scratch.appendingPathComponent("sync/unknown/\(name).userdb.txt")
        if files.fileExists(atPath: path.path) { try files.removeItem(at: path) }
        let count = takeSnapshot(name, scratch.appendingPathComponent("check.tsv").path)
        guard count >= 0, let size = try path.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
            throw Failure.mismatch
        }
        let text = try String(contentsOf: path, encoding: .utf8)
        guard text.hasSuffix("\n"), text.contains("#@/db_name\t\(name)\n"),
              text.contains("#@/db_type\tuserdb\n") else { throw Failure.mismatch }
        var result = Snapshot()
        for line in text.split(separator: "\n") {
            if line.hasPrefix("#@/tick\t") {
                guard let tick = Int(line.dropFirst(8)) else { throw Failure.mismatch }
                result.tick = tick
            }
            if line.hasPrefix("#") { continue }
            let fields = line.split(separator: "\t")
            guard fields.count == 3, fields[0].hasSuffix(" ") else { throw Failure.mismatch }
            let value = fields[2].split(separator: " ")
            guard value.count == 3, value[0].hasPrefix("c="), value[1].hasPrefix("d="), value[2].hasPrefix("t="),
                  let count = Int(value[0].dropFirst(2)), let weight = Double(value[1].dropFirst(2)),
                  let tick = Int(value[2].dropFirst(2)) else { throw Failure.mismatch }
            result.entries.append(Entry(dictionary: name, word: String(fields[1]), code: String(fields[0].dropLast()),
                                        count: count, weight: weight, tick: tick))
        }
        guard result.entries.filter({ $0.count >= 0 }).count == count else { throw Failure.mismatch }
        try check(result, for: name)
        return result
    }

    private static func prepare(_ snapshot: Snapshot, named name: String, in scratch: URL) throws {
        // Never forward arbitrary files to levers. Construct a new document with
        // a fixed database name and checked scalar fields, including deleted rows.
        var text = "# Rime user dictionary\n#@/db_name\t\(name)\n#@/db_type\tuserdb\n#@/tick\t\(snapshot.tick)\n"
        for row in snapshot.entries {
            text += "\(row.code) \t\(row.word)\tc=\(row.count) d=\(row.weight) t=\(row.tick)\n"
        }
        let path = scratch.appendingPathComponent("import.userdb.txt")
        try Data(text.utf8).write(to: path, options: .atomic)
        guard restoreSnapshot(path.path) != 0 else { throw Failure.mismatch }
        let actual = try readSnapshot(name, in: scratch)
        // Rime normalizes recency to the latest tick when merging snapshots.
        let counts = Dictionary(uniqueKeysWithValues: actual.entries.map { ($0.key, $0.count) })
        guard counts.count == snapshot.entries.count,
              snapshot.entries.allSatisfy({ counts[$0.key] == $0.count }) else { throw Failure.mismatch }
    }

    private static func maintain<T>(_ operation: (URL, URL) throws -> (T, [String])) throws -> T {
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let size = path.count
        guard currentProfile(&path, size) != 0 else { throw Failure.busy }
        let live = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        let scratch = live.appendingPathComponent(".lexicon-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var keepBackup = false
        defer { if !keepBackup { try? files.removeItem(at: scratch) } }
        let installation = scratch.appendingPathComponent("installation.yaml")
        try Data("installation_id: unknown\n".utf8).write(to: installation)
        var exchanged = [(URL, URL, UInt32)]()
        var resumed = false
        func resume() -> Bool {
            try? Data("installation_id: unknown\nsync_dir: sync\n".utf8).write(to: installation, options: .atomic)
            return exitMaintenance(live.path) != 0
        }
        do {
            guard enterMaintenance(scratch.path) != 0 else { throw Failure.busy }
            for name in names {
                let db = database(name, in: live)
                if files.fileExists(atPath: db.path) {
                    let kind = try db.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                    guard kind.isSymbolicLink == false, kind.isDirectory == true else { throw Failure.invalid }
                    for item in try files.contentsOfDirectory(at: db, includingPropertiesForKeys: [.isRegularFileKey]) {
                        let props = try item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        guard props.isRegularFile == true, props.isSymbolicLink == false else { throw Failure.invalid }
                    }
                }
            }
            let (result, replace) = try operation(live, scratch)
            for name in replace {
                let new = database(name, in: scratch), old = database(name, in: live)
                let flags = UInt32(files.fileExists(atPath: old.path) ? RENAME_SWAP : RENAME_EXCL)
                guard renamex_np(new.path, old.path, flags) == 0 else { throw Failure.mismatch }
                exchanged.append((old, new, flags))
                #if LEXICON_TEST
                if failAfterFirstSwap { throw Failure.mismatch }
                #endif
            }
            resumed = resume()
            guard resumed else { throw Failure.restart }
            return result
        } catch {
            for (old, new, flags) in exchanged.reversed() {
                if renamex_np(old.path, new.path, flags) != 0 { keepBackup = true }
            }
            if !resumed && !resume() { throw Failure.restart }
            if keepBackup { throw Failure.rollback }
            throw error
        }
    }
}
