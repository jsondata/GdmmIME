import Foundation

/// Preserve a case-marked project name at the end of a Chinese composition.
/// Capture just the prefix already displayed by this controller. Do not ask the
/// client for text or invoke another engine for every additional letter.
struct MixedInput {
    // Protect existing combinations such as B站 and U盘, also when followed by pinyin.
    private static let compoundCodes: Set<String> = {
        let file = Bundle.main.bundleURL.appendingPathComponent("Contents/SharedSupport/en_dicts/cn_en.txt")
        guard let input = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Set(input.split(separator: "\n").compactMap { row in
            let fields = row.split(separator: "\t")
            guard !row.hasPrefix("#"), fields.count > 1, fields[1].first?.isUppercase == true else { return nil }
            return fields[1].lowercased()
        })
    }()
    private var prefix: (keys: String, word: String)?

    mutating func observe(spelling: String?, first: String?) {
        guard let spelling, let first, ContextModel.han(first, limit: 16) else {
            prefix = nil
            return
        }
        prefix = (spelling, first)
    }

    func suggestion(raw: String, engine: String) -> String? {
        guard let prefix, raw.hasPrefix(prefix.keys), raw.utf8.count <= 64 else { return nil }
        let tail = raw.utf8.dropFirst(prefix.keys.utf8.count)
        guard (3...32).contains(tail.count), let first = tail.first, (65...90).contains(first),
              tail.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
        // Known products often have display spellings such as Node.js, VS Code
        // or GitHub. Keep these conversions, including pinyin after them.
        let letters = engine.unicodeScalars.filter { $0.isASCII && CharacterSet.letters.contains($0) }
        let literal = String(decoding: tail, as: UTF8.self)
        let converted = String(String.UnicodeScalarView(letters)).lowercased()
        if converted.count >= 2, literal.lowercased().hasPrefix(String(converted.prefix(2))) { return nil }
        let lower = literal.lowercased()
        for end in Array(lower.indices.dropFirst(2)) + [lower.endIndex] {
            if Self.compoundCodes.contains(String(lower[..<end])) { return nil }
        }
        return prefix.word + literal
    }
}
