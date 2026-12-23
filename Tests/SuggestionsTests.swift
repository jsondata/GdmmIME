import Foundation

@main
struct SuggestionsTests {
    static func main() throws {
        let arguments = CommandLine.arguments
        precondition(arguments.count == 4)
        let seed = URL(fileURLWithPath: arguments[1])
        let folder = URL(fileURLWithPath: arguments[2])
        let file = folder.appendingPathComponent("private/counts.json")
        let model = LocalSuggestions(seedURL: seed, userURL: file)
        let manager = FileManager.default
        let defaults = ["天气", "下午", "晚上"]
        if arguments[3] == "learn" {
            let list = try String(contentsOf: seed, encoding: .utf8)
            var rows = Set<String>()
            for line in list.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
                let cells = line.split(separator: "\t").map(String.init)
                let context = cells[0]
                let choices = Array(cells.dropFirst())
                precondition(rows.insert(context).inserted, "Duplicate context: \(context)")
                precondition(!choices.isEmpty && Set(choices).count == choices.count, "Duplicate: \(context)")
                precondition(model.suggestions(after: context, limit: choices.count) == choices,
                             "Default order: \(context)")
            }
            precondition(model.suggestions(after: "今天", limit: 3) == defaults)
            precondition(model.suggestions(after: "天气", limit: 3) == ["不错", "怎么样", "预报"])
            precondition(model.suggestions(after: "你觉得明天天气", limit: 1) == ["怎么样"])
            precondition(model.suggestions(after: "很久以前，今天", limit: 3) == defaults)
            let combined = model.suggestions(after: "明天天气", limit: 50)
            precondition(combined.contains("很好") && Set(combined).count == combined.count)
            precondition(model.suggestions(after: "今天", limit: 0).isEmpty)
            precondition(model.suggestions(after: "今天", limit: -1).isEmpty)
            for invalid in ["", "天气！", "今天 ", "今天Mac", "天气\n", "123"] {
                precondition(model.suggestions(after: invalid, limit: 4).isEmpty)
            }
            model.learn(previous: "今天", next: "这是私人内容")
            model.learn(previous: "今天", next: "Mac")
            model.learn(previous: "今天", next: "123")
            model.learn(previous: "未知词组", next: "你好")
            model.flush()
            precondition(!manager.fileExists(atPath: file.path))
            model.learn(previous: "今天", next: "晚上")
            precondition(model.suggestions(after: "今天", limit: 1) == ["晚上"])
            model.learn(previous: "今天", next: "天气")
            precondition(model.suggestions(after: "今天", limit: 2) == ["天气", "晚上"])
            DispatchQueue.concurrentPerform(iterations: 100) { _ in
                model.learn(previous: "我想今天", next: "晚上")
                _ = model.suggestions(after: "今天", limit: 3)
            }
            model.flush()
            let counts = try JSONDecoder().decode([String: UInt16].self, from: Data(contentsOf: file))
            precondition(counts.values.sorted() == [1, 101])
            precondition(counts.keys.allSatisfy { Data(base64Encoded: $0)?.count == 16 })
            let attributes = try manager.attributesOfItem(atPath: file.path)
            precondition(attributes[.posixPermissions] as? Int == 0o600)
            print("Validated \(rows.count) contexts, suffix ranking, input boundaries, privacy and learning.")
        } else {
            precondition(model.suggestions(after: "今天", limit: 1) == ["晚上"])
            model.learn(previous: "今天", next: "下午")
            model.clearLearned()
            precondition(model.suggestions(after: "今天", limit: 3) == defaults)
            precondition(!manager.fileExists(atPath: file.path))
            try Data("invalid".utf8).write(to: file)
            let recovered = LocalSuggestions(seedURL: seed, userURL: file)
            precondition(recovered.suggestions(after: "今天", limit: 3) == defaults)
            recovered.learn(previous: "今天", next: "下午")
            recovered.flush()
            let reloaded = LocalSuggestions(seedURL: seed, userURL: file)
            precondition(reloaded.suggestions(after: "今天", limit: 1) == ["下午"])
            let missing = LocalSuggestions(seedURL: folder.appendingPathComponent("missing"), userURL: file)
            precondition(missing.suggestions(after: "今天", limit: 5).isEmpty)
            print("Restart, deletion during a pending save, damaged data and missing seeds passed.")
        }
    }
}
