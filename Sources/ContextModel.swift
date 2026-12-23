import Foundation

// Per-client, volatile state. Never ask a host for surrounding text.
struct InputContext {
    private var tail = ""
    private var lastWord = ""
    private var end: Int?
    private var time: TimeInterval = 0

    mutating func check(_ selection: NSRange?, allowMarkOffset: Bool = false, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !tail.isEmpty else { return }
        let validLocation = selection?.location == end || (allowMarkOffset && selection?.location == end.map { $0 + 1 })
        if now - time > 25 || selection?.length != 0 || !validLocation { self = Self() }
    }

    mutating func append(_ word: String, selection: NSRange?,
                         now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard ContextModel.han(word, limit: 64), let selection, selection.length == 0,
              selection.location != NSNotFound else { self = Self(); return }
        tail = String((tail + word).suffix(6))
        lastWord = String(word.suffix(6))
        end = selection.location
        time = now
    }

    var previous: String { lastWord }
    var suffix: String { tail }
}

// Lightweight back-off model. Personal bigrams outrank the static language
// hints only after repeated use. The left-hand word and spelling are digests.
final class ContextModel {
    struct Pair: Codable, Equatable {
        var left: String
        var spelling: String
        var word: String
        var count: Int
        var updated: Date
    }
    struct DataSet: Codable, Equatable {
        var shortcuts: [String: String] = [:]
        var pairs: [String: Pair] = [:]

        func validated() throws -> Self {
            guard shortcuts.count <= 1000, pairs.count <= 1024,
                  shortcuts.allSatisfy({ ContextModel.validShortcut($0.key, $0.value) }),
                  pairs.allSatisfy({ key, pair in
                      (2...10000).contains(pair.count) && ContextModel.han(pair.word, limit: 8)
                      && Data(base64Encoded: pair.left)?.count == 16
                      && Data(base64Encoded: pair.spelling)?.count == 16
                      && key == ContextModel.key(pair.left, pair.spelling, pair.word)
                  }) else { throw CocoaError(.fileReadCorruptFile) }
            return self
        }
    }
    static func validShortcut(_ code: String, _ word: String) -> Bool {
        RecentCandidateChoices.accepts(code) && (1...64).contains(word.count) &&
            word.utf8.count <= 512 && !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            word.rangeOfCharacter(from: .controlCharacters) == nil
    }

    private static func key(_ left: String, _ code: String, _ word: String) -> String {
        RecentCandidateChoices.id(left + code + word)
    }
    private var pending: Set<String> = []
    private var index: [String: [Pair]] = [:]
    private(set) var data = DataSet()
    private let url: URL
    private let queue = DispatchQueue(label: "gdmm.context", qos: .utility)
    init(url: URL) {
        self.url = url
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4_194_304,
           let raw = try? Data(contentsOf: url),
           let restored = try? JSONDecoder().decode(DataSet.self, from: raw).validated() {
            data = restored
            reindex()
        }
    }
    static func han(_ word: String, limit: Int) -> Bool {
        (1...limit).contains(word.unicodeScalars.count) &&
        word.unicodeScalars.allSatisfy { (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
    }
    private func reindex() {
        index = Dictionary(grouping: data.pairs.values, by: { $0.left })
    }
    func flush() { queue.sync {} }
    func resetPending() { pending.removeAll() }
    func replace(_ value: DataSet) throws {
        let validated = try value.validated()
        flush()
        try LocalProfileFile.save(validated, at: url)
        data = validated
        resetPending()
        reindex()
    }

    func forget(after previous: String, spelling: String, word: String) {
        let id = Self.key(RecentCandidateChoices.id(previous), RecentCandidateChoices.id(spelling), word)
        pending.remove(id)
        guard data.pairs.removeValue(forKey: id) != nil else { return }
        reindex()
        let snapshot = data
        queue.async { [url] in LocalProfileFile.write(snapshot, at: url) }
    }
    func observe(after previous: String, spelling: String, word: String) {
        guard Self.han(previous, limit: 6), Self.han(word, limit: 8),
              previous != word, RecentCandidateChoices.accepts(spelling) else { return }
        let left = RecentCandidateChoices.id(previous)
        let code = RecentCandidateChoices.id(spelling)
        let id = Self.key(left, code, word)
        if data.pairs[id] == nil && !pending.contains(id) {
            if pending.count >= 512 { pending.removeAll() }
            pending.insert(id)
            return
        }
        pending.remove(id)
        if data.pairs[id] == nil && data.pairs.count >= 1024,
           let oldest = data.pairs.min(by: { $0.value.updated < $1.value.updated }) {
            data.pairs[oldest.key] = nil
            reindex()
        }
        let pair = Pair(left: left, spelling: code, word: word, count: min(10000, (data.pairs[id]?.count ?? 1) + 1),
                        updated: Date())
        data.pairs[id] = pair
        index[left, default: []].removeAll { $0.spelling == code && $0.word == word }
        index[left, default: []].append(pair)
        let snapshot = data
        queue.async { [url] in LocalProfileFile.write(snapshot, at: url) }
    }
    func suggestions(after previous: String, spelling: String? = nil) -> [String] {
        guard !previous.isEmpty, let entries = index[RecentCandidateChoices.id(previous)] else { return [] }
        let code = spelling.map(RecentCandidateChoices.id)
        return entries.filter { code == nil || $0.spelling == code }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.updated > $1.updated }.map(\.word)
    }

    // Longest suffix first. Deliberately leave ambiguous contexts to Rime.
    private static let hints: [String: [String: String]] = [
        "de": [
            "我":"的", "你":"的", "他":"的", "她":"的", "它":"的", "我们":"的", "大家":"的",
            "自己":"的", "公司":"的", "喜欢":"的", "这个":"的", "以前":"的", "昨天":"的", "最新":"的",
            "跑":"得", "说":"得", "做":"得", "走":"得", "看":"得", "写":"得", "笑":"得", "打":"得",
            "学":"得", "吃":"得", "听":"得", "睡":"得", "觉":"得", "记":"得", "变":"得", "值":"得",
            "慢慢":"地", "认真":"地", "轻轻":"地", "悄悄":"地", "快速":"地", "不断":"地",
            "高兴":"地", "安静":"地", "积极":"地", "仔细":"地", "渐渐":"地", "默默":"地"
        ],
        "guo": ["中":"国", "美":"国", "祖":"国", "法":"国", "英":"国"],
        "shoudao": ["文件":"收到", "消息":"收到", "邮件":"收到", "快递":"收到", "已经":"收到"],
        "shoudaole": ["文件":"收到了", "消息":"收到了", "邮件":"收到了", "快递":"收到了", "已经":"收到了"],
        "zuo": ["请":"坐", "想":"做", "一起":"做", "先":"做", "乘":"坐"],
        "zai": ["现在":"在", "还":"在", "正":"在", "下次":"再", "以后":"再", "明天":"再", "稍后":"再"],
        "shi": ["城市":"市", "这":"是", "就":"是", "或许":"是", "有些":"事", "做":"事", "同":"时"],
        "ta": ["女儿":"她", "妈妈":"她", "妹妹":"她", "姐姐":"她", "哥哥":"他", "爸爸":"他"]
    ]
    static func hint(after tail: String, spelling: String) -> String? {
        guard !tail.isEmpty, let row = hints[spelling] else { return nil }
        for i in tail.indices {
            if let word = row[String(tail[i...])] { return word }
        }
        return nil
    }
}
