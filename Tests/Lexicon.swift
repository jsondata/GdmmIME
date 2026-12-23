import Foundation

@_silgen_name("TeachWord") func teach(_ code: UnsafePointer<CChar>, _ word: UnsafePointer<CChar>, _ times: Int32) -> Int32
@_silgen_name("TeachWubi") func teachWubi(_ code: UnsafePointer<CChar>, _ word: UnsafePointer<CChar>, _ times: Int32) -> Int32

@_cdecl("ExerciseLexicon") func exerciseLexicon() {
    do {
        try runTests()
    } catch {
        print("Lexicon error:", error)
        exit(1)
    }
}

private func runTests() throws {
    typealias DB = RimeLexicon
    func list() throws -> [DB.Entry] { try DB.entries(in: DB.export()) }
    let profile = URL(fileURLWithPath: CommandLine.arguments[1])
    let initial = try list()
    precondition(initial.isEmpty)
    precondition(teach("shishi", "世事", 0) > 0)
    precondition(teach("shishi", "世事", 12) == 0)
    precondition(teach("keyboard", "keyboard", 2) >= 0)
    precondition(teachWubi("wqvb", "你好", 2) >= 0)
    let backup = try DB.export()
    try DB.validate(backup)
    let data = try DB.entries(in: backup)
    precondition(data.contains { $0.word == "keyboard" && $0.dictionary == "guangdian_cat_english" })
    precondition(data.contains { $0.word == "你好" && $0.dictionary == DB.wubiDictionary })
    guard let learned = data.first(where: { $0.word == "世事" }) else { fatalError("missing learned word") }
    precondition(learned.count == 12 && learned.code == "shi shi")
    precondition(teach("nihao", "你好", 2) >= 0)
    try DB.remove(learned)
    let remaining = try list()
    precondition(!remaining.contains { $0.word == "世事" })
    precondition(remaining.contains { $0.word == "你好" })
    precondition(teach("shishi", "世事", 0) > 0)
    try DB.clear()
    let empty = try list()
    precondition(empty.isEmpty)
    try DB.replace(backup)
    precondition(teach("shishi", "世事", 0) == 0)
    let restored = try list()
    precondition(restored.map(\.word) == data.map(\.word))
    precondition(restored.map(\.count) == data.map(\.count))
    let legacy = backup.filter { $0.key != DB.wubiDictionary }
    try DB.replace(legacy)
    let afterLegacyRestore = try list()
    precondition(afterLegacyRestore.contains { $0.word == "你好" && $0.dictionary == DB.wubiDictionary })
    DB.failAfterFirstSwap = true
    do { try DB.clear(); fatalError("partial swap did not roll back") } catch {}
    DB.failAfterFirstSwap = false
    var damaged = backup
    damaged["guangdian_cat"] = Data("invalid".utf8)
    do { try DB.replace(damaged); fatalError("bad file accepted") } catch {}
    var injected = backup
    injected["guangdian_cat"] = Data(String(decoding: backup["guangdian_cat"]!, as: UTF8.self)
        .replacingOccurrences(of: "世事", with: "bad\\n#@/db_name\\tother").utf8)
    do { try DB.replace(injected); fatalError("bad word accepted") } catch {}
    let intact = try list()
    precondition(intact.map(\.word) == restored.map(\.word))
    precondition(teach("shishi", "世事", 0) == 0)
    let debris = try FileManager.default.contentsOfDirectory(atPath: profile.path).filter { $0.hasPrefix(".lexicon-") }
    precondition(debris.isEmpty)
    print("Rime lexicon: Chinese/English export, deletion, clear, restore, ranking, rollback and invalid import passed.")
}
