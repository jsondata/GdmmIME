import Foundation

// The Ice dictionary is a list of weighted words, not a corpus of sentences.
// Use complete phrases and require both sides to occur as common words on their own.
private let minimumPhraseWeight = 10_500
private let minimumWordWeight = 30_000
private let maximumSuggestions = 9

private func readWeights(_ url: URL) throws -> [String: Int] {
    let input = try String(contentsOf: url, encoding: .utf8)
    let tab = UInt8(ascii: "\t")
    var weights = [String: Int]()
    for bytes in input.utf8.split(separator: UInt8(ascii: "\n")) where bytes.first != UInt8(ascii: "#") {
        let line = bytes.last == UInt8(ascii: "\r") ? bytes.dropLast() : bytes
        guard let first = line.firstIndex(of: tab), let last = line.lastIndex(of: tab), first != last else { continue }
        let weightText = String(decoding: line[line.index(after: last)...], as: UTF8.self)
        guard let weight = Int(weightText), weight >= minimumPhraseWeight else { continue }
        let word = String(decoding: line[..<first], as: UTF8.self)
        guard (2...8).contains(word.unicodeScalars.count),
              word.unicodeScalars.allSatisfy({ (0x4E00...0x9FFF).contains($0.value) }) else { continue }
        // Alternative pronunciations are duplicate entries, not extra evidence.
        weights[word] = max(weight, weights[word, default: 0])
    }
    return weights
}

// Common false positives in this dictionary include proper names, company
// suffixes, forum metadata and fragments such as 数据 + 库中.
private let excludedWords: Set<String> = [
    "阿尔", "毛泽东", "邓小平", "江泽民", "胡锦涛", "周恩来", "马克思", "列宁",
    "主席", "总理", "书记", "同志", "女士", "先生", "主义", "常委会", "人民政府",
    "有限公司", "有限责任", "股份", "分行", "董事长", "制药", "日内", "库中",
    "本站", "本帖", "版主", "发帖", "注册时间", "一星", "私服", "破解版", "代开",
    "情趣", "阴茎", "性功能", "色情", "美女"
]
private let excludedPhrases: Set<String> = [
    "明天科技", "银河动力", "众生制药", "金牛实业", "金牛能源", "第二届中国",
    "成人电影", "成人用品", "黄色电影"
]

private func splitPhrase(_ phrase: String, weights: [String: Int]) -> (String, String)? {
    let length = phrase.count
    guard length >= 4 else { return nil }
    var split: (String, String)?
    for index in max(2, length - 4)...min(4, length - 2) {
        let context = String(phrase.prefix(index))
        let word = String(phrase.dropFirst(index))
        guard let left = weights[context], let right = weights[word],
              min(left, right) >= minimumWordWeight else { continue }
        // Avoid guessing the boundary if several word pairs fit or a stronger
        // three-character word spans the cut, e.g. 市民 + 政局 vs. 民政局.
        if split != nil { return nil }
        if length == 4 {
            let prefix = weights[String(phrase.prefix(3)), default: 0]
            let suffix = weights[String(phrase.suffix(3)), default: 0]
            if max(prefix, suffix) >= min(left, right) { return nil }
        }
        split = (context, word)
    }
    return split
}

private func compilePairs(dictionary: URL, seeds: URL, output: URL) throws {
    let weights = try readWeights(dictionary)
    guard !weights.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    var rows = [String: [String]]()
    var order = [String]()
    let source = try String(contentsOf: seeds, encoding: .utf8)
    for line in source.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
        let fields = line.split(separator: "\t").map(String.init)
        guard fields.count >= 2, let context = fields.first else { continue }
        if rows[context] == nil { order.append(context) }
        for word in fields.dropFirst() where !rows[context, default: []].contains(word) {
            rows[context, default: []].append(word)
        }
    }

    var pairs = [String: [(word: String, weight: Int)]]()
    var occurrences = [String: Int]()
    for (phrase, weight) in weights {
        guard !excludedPhrases.contains(phrase), let (context, word) = splitPhrase(phrase, weights: weights),
              !excludedWords.contains(context), !excludedWords.contains(word),
              word != context, word.first != context.last else { continue }
        pairs[context, default: []].append((word, weight))
        occurrences[context, default: 0] += 1
        occurrences[word, default: 0] += 1
    }

    for context in pairs.keys.sorted() {
        guard let choices = pairs[context],
              weights[context, default: 0] >= 60_000 || occurrences[context, default: 0] >= 2 else { continue }
        let ranked = choices.sorted {
            if $0.weight != $1.weight { return $0.weight > $1.weight }
            return $0.word < $1.word
        }
        var row = rows[context] ?? []
        // Isolated names and technical fragments rarely appear in multiple pairs.
        for choice in ranked where occurrences[choice.word, default: 0] >= 3 {
            if row.count >= maximumSuggestions { break }
            if !row.contains(choice.word) { row.append(choice.word) }
        }
        if row.isEmpty { continue }
        if rows[context] == nil { order.append(context) }
        rows[context] = row
    }

    var result = ""
    for context in order {
        guard let words = rows[context] else { continue }
        result += context + "\t" + words.joined(separator: "\t") + "\n"
    }
    try result.write(to: output, atomically: true, encoding: .utf8)
}

guard CommandLine.arguments.count == 4 else {
    FileHandle.standardError.write(Data("Usage: CompilePairs base.dict.yaml Predictions.tsv output.tsv\n".utf8))
    exit(2)
}
let files = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
try compilePairs(dictionary: files[0], seeds: files[1], output: files[2])
