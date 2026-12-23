import Foundation
import CryptoKit

/// A short run of explicit choices can override older frequency counts for the same spelling.
final class RecentCandidateChoices {
    struct Entry: Codable {
        var recent: String
        var count: Int
        var preferred: String?
        var updated: Date
    }

    private static let threshold = 3
    private static let maximumEntries = 512
    private let url: URL
    private let writes = DispatchQueue(label: "gdmm.candidate-choices", qos: .utility)
    private var entries: [String: Entry] = [:]

    init(url: URL) {
        self.url = url
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size <= Self.maximumEntries * 256,
           let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([String: Entry].self, from: data),
           saved.count <= Self.maximumEntries {
            entries = saved.filter { (1...Self.threshold).contains($0.value.count) }
        }
    }

    static func accepts(_ spelling: String) -> Bool {
        let bytes = spelling.utf8
        return (1...32).contains(bytes.count) && bytes.allSatisfy { (97...122).contains($0) }
    }

    func preferredID(for spelling: String) -> String? {
        guard Self.accepts(spelling) else { return nil }
        return entries[Self.id(spelling)]?.preferred
    }

    func record(spelling: String, word: String) {
        guard Self.accepts(spelling), (1...8).contains(word.unicodeScalars.count),
              word.unicodeScalars.allSatisfy({ (0x3400...0x4DBF).contains($0.value) ||
                                               (0x4E00...0x9FFF).contains($0.value) }) else { return }
        let key = Self.id(spelling)
        let candidate = Self.id(word)
        let previous = entries[key]
        if let previous, previous.recent == candidate && previous.count == Self.threshold {
            // Keep frequently used preferences out of the eviction queue.
            if Date().timeIntervalSince(previous.updated) > 3600 {
                entries[key]?.updated = Date()
                save()
            }
            return
        }
        let count = previous?.recent == candidate ? (previous?.count ?? 0) + 1 : 1
        if previous == nil, entries.count >= Self.maximumEntries,
           let oldest = entries.min(by: { $0.value.updated < $1.value.updated }) {
            entries[oldest.key] = nil
        }
        entries[key] = Entry(recent: candidate, count: count,
                             preferred: count >= Self.threshold ? candidate : previous?.preferred, updated: Date())
        save()
    }

    func forget(spelling: String, word: String) {
        guard Self.remove(spelling: spelling, word: word, from: &entries) else { return }
        save()
    }

    @discardableResult
    static func remove(spelling: String, word: String, from entries: inout [String: Entry]) -> Bool {
        let key = Self.id(spelling)
        let candidate = Self.id(word)
        guard var entry = entries[key] else { return false }
        if entry.recent == candidate {
            entries[key] = nil
            if let preferred = entry.preferred, preferred != candidate {
                entries[key] = Entry(recent: preferred, count: Self.threshold, preferred: preferred, updated: entry.updated)
            }
        } else if entry.preferred == candidate {
            entry.preferred = nil
            entries[key] = entry
        } else {
            return false
        }
        return true
    }

    var snapshot: [String: Entry] { entries }

    static func validate(_ state: [String: Entry]) throws {
        func digest(_ s: String) -> Bool { Data(base64Encoded: s)?.count == 16 }
        guard state.count <= maximumEntries, state.allSatisfy({ key, value in
            digest(key) && digest(value.recent) && (value.preferred.map(digest) ?? true) &&
            (1...threshold).contains(value.count)
        }) else { throw CocoaError(.fileReadCorruptFile) }
    }
    func replace(_ value: [String: Entry]) throws {
        try Self.validate(value)
        flush()
        try LocalProfileFile.save(value, at: url)
        entries = value
    }
    func flush() {
        writes.sync {}
    }

    static func id(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8)).prefix(16)).base64EncodedString()
    }

    private func save() {
        let snapshot = entries
        writes.async { [url] in LocalProfileFile.write(snapshot, at: url) }
    }
}
