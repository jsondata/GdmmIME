import Foundation

@main
enum ContextTests {
    static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("personal.json")
        let model = ContextModel(url: url)
        for (tail, word) in ["我":"的", "跑":"得", "非常认真":"地", "你说":"得", "这是我":"的"] {
            precondition(ContextModel.hint(after: tail, spelling: "de") == word)
            precondition(ContextModel.hint(after: tail, spelling: "dei") == nil)
        }
        var state = InputContext()
        state.append("昨天", selection: NSMakeRange(2, 0), now: 5)
        state.check(NSMakeRange(2, 0), now: 6)
        state.append("我", selection: NSMakeRange(3, 0), now: 7)
        precondition(state.suffix == "昨天我" && state.previous == "我")
        state.check(NSMakeRange(2, 0), now: 10)
        precondition(state.suffix.isEmpty)
        state.append("今天", selection: NSMakeRange(2, 0), now: 9)
        state.check(NSMakeRange(2, 0), now: 40)
        precondition(state.previous.isEmpty)
        model.observe(after: "广电", spelling: "maomao", word: "猫猫")
        precondition(model.suggestions(after: "广电").isEmpty && !FileManager.default.fileExists(atPath: url.path))
        model.observe(after: "广电", spelling: "maomao", word: "猫猫")
        model.flush()
        let raw = try String(contentsOf: url, encoding: .utf8)
        precondition(!raw.contains("广电") && !raw.contains("maomao"))
        let restored = ContextModel(url: url)
        precondition(restored.suggestions(after: "广电", spelling: "maomao") == ["猫猫"])
        precondition(restored.suggestions(after: "广电", spelling: "mao").isEmpty)
        precondition(restored.suggestions(after: "其他").isEmpty)
        try restored.replace(.init(shortcuts: ["gdmm": "广电猫猫"]))
        precondition(ContextModel(url: url).data.shortcuts["gdmm"] == "广电猫猫")
        precondition(!ContextModel.validShortcut("hello@", "x") && !ContextModel.validShortcut("xx", "x\ny"))
        print("Context model: de/dei, cursor boundaries, timeout, new word pairs, persistence and shortcuts passed")
    }
}
