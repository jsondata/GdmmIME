import Foundation
import CryptoKit

/// Only choices from the bundled phrase pairs are learnable. No input buffer is saved.
final class LocalSuggestions {
    private struct Choice {
        let word: String
        let id: String
    }

    private static let maximumLength = 6
    private static let maximumPairs = 2048
    private static let storage = DispatchQueue(label: "gdmm.predictions", qos: .utility)
    private let table: [String: [Choice]]
    private let knownIDs: Set<String>
    private let userURL: URL
    private let lock = NSLock()
    private var counts: [String: UInt16]
    private var writePending = false

    init(seedURL: URL, userURL: URL) {
        self.userURL = userURL
        let table = Self.readTable(seedURL)
        self.table = table
        let knownIDs = Set(table.values.flatMap { $0.map(\.id) })
        self.knownIDs = knownIDs
        counts = Self.storage.sync { Self.readCounts(userURL, knownIDs: knownIDs) }
    }

    func suggestions(after text: String, limit: Int, personalized: Bool = true) -> [String] {
        guard limit > 0 else { return [] }
        let snapshot = personalized ? lock.withLock { counts } : [:]
        var output = [String]()
        var seen = Set<String>()
        for choices in matchingRows(after: text) {
            // Stable sorting retains the curated order when frequencies are tied.
            let ranked = choices.sorted { snapshot[$0.id, default: 0] > snapshot[$1.id, default: 0] }
            for choice in ranked where seen.insert(choice.word).inserted {
                output.append(choice.word)
                if output.count == limit { return output }
            }
        }
        return output
    }

    func learn(previous: String, next: String) {
        guard userURL.isFileURL, Self.validWord(next) else { return }
        for choices in matchingRows(after: previous) {
            guard let choice = choices.first(where: { $0.word == next }) else { continue }
            lock.withLock {
                if counts[choice.id] == nil && counts.count >= Self.maximumPairs {
                    counts = counts.compactMapValues { $0 > 1 ? $0 / 2 : nil }
                    if counts.count >= Self.maximumPairs, let least = counts.min(by: { $0.value < $1.value }) {
                        counts[least.key] = nil
                    }
                }
                counts[choice.id] = min(counts[choice.id, default: 0], UInt16.max - 1) + 1
                guard !writePending else { return }
                writePending = true
                Self.storage.async {
                    let snapshot = self.lock.withLock {
                        self.writePending = false
                        return self.counts
                    }
                    if !snapshot.isEmpty { LocalProfileFile.write(snapshot, at: self.userURL) }
                }
            }
            return
        }
    }

    var snapshot: [String: UInt16] { lock.withLock { counts } }
    func validate(_ value: [String: UInt16]) throws {
        guard value.count <= Self.maximumPairs, value.allSatisfy({
            Data(base64Encoded: $0.key)?.count == 16 && $0.value > 0
        }) else { throw CocoaError(.fileReadCorruptFile) }
    }
    func replace(_ value: [String: UInt16]) throws {
        try validate(value)
        let filtered = value.filter { knownIDs.contains($0.key) }
        flush()
        try LocalProfileFile.save(filtered, at: userURL)
        lock.withLock { counts = filtered }
    }

    func clearLearned() {
        lock.withLock {
            counts.removeAll()
            writePending = false
            if userURL.isFileURL {
                Self.storage.async { [userURL] in _ = unlink(userURL.path) }
            }
        }
        flush()
    }

    /// Called on normal application termination, never on the typing path.
    func flush() {
        Self.storage.sync {}
    }

    private func matchingRows(after text: String) -> [[Choice]] {
        // Longer phrases take priority. Do not cross punctuation, spaces, or English text.
        let tail = text.unicodeScalars.suffix(Self.maximumLength).reversed().prefix(while: Self.isHan)
        let suffix = String(String.UnicodeScalarView(tail.reversed()))
        return suffix.indices.compactMap { table[String(suffix[$0...])] }
    }

    private static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
    }

    private static func validWord(_ word: String) -> Bool {
        let scalars = word.unicodeScalars
        return !word.isEmpty && scalars.count <= maximumLength && scalars.allSatisfy(isHan)
    }

    private static func readTable(_ url: URL) -> [String: [Choice]] {
        guard url.isFileURL, let source = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var table = [String: [Choice]]()
        for line in source.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let context = fields.first, validWord(context) else { continue }
            for word in fields.dropFirst() where validWord(word) {
                guard !table[context, default: []].contains(where: { $0.word == word }) else { continue }
                // Stable IDs survive edits to the order of the bundled suggestions.
                let pair = Data("\(context)\t\(word)".utf8)
                let id = Data(SHA256.hash(data: pair).prefix(16)).base64EncodedString()
                table[context, default: []].append(Choice(word: word, id: id))
            }
        }
        return table
    }

    private static func readCounts(_ url: URL, knownIDs: Set<String>) -> [String: UInt16] {
        guard url.isFileURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size <= maximumPairs * 64,
              let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: UInt16].self, from: data),
              values.count <= maximumPairs else { return [:] }
        return values.filter { knownIDs.contains($0.key) && $0.value > 0 }
    }

}

enum LocalProfileFile {
    static func write<T: Encodable>(_ value: T, at url: URL) {
        try? save(value, at: url)
    }

    static func save<T: Encodable>(_ value: T, at url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard FileManager.default.createFile(atPath: temporary.path, contents: data,
                                             attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if rename(temporary.path, url.path) != 0 {
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            unlink(temporary.path)
            throw POSIXError(error)
        }
    }
}
