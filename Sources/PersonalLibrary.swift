import AppKit

/// The user explicitly chooses the destination of every backup. No learned files
/// are selected by pathname from a backup. All stores must validate before use.
final class PersonalLibrary {
    private unowned let owner: CatDelegate
    init(_ owner: CatDelegate) { self.owner = owner }

    struct Learned: Codable {
        var context: ContextModel.DataSet
        var choices: [String: RecentCandidateChoices.Entry]
        var suggestions: [String: UInt16]
    }
    struct Archive: Codable {
        var format = "GdmmIME.personal.v1"
        var rime: [String: Data]
        var learned: Learned
    }
    private var snapshot: Learned {
        Learned(context: owner.contextModel.data, choices: owner.candidateChoices.snapshot,
                suggestions: owner.suggestions.snapshot)
    }

    func entries() throws -> [RimeLexicon.Entry] {
        try maintain { try RimeLexicon.entries(in: RimeLexicon.export()) }
    }
    func remove(_ item: RimeLexicon.Entry) throws {
        if item.dictionary == RimeLexicon.wubiDictionary {
            try maintain { try RimeLexicon.remove(item) }
            return
        }
        var value = snapshot
        // Do not leave the word pinned by a second learner after the user
        // removed it. Keep intentional shortcuts and other pronunciations.
        let spelling = item.code.replacingOccurrences(of: " ", with: "").lowercased()
        let code = RecentCandidateChoices.id(spelling)
        RecentCandidateChoices.remove(spelling: spelling, word: item.word, from: &value.choices)
        value.context.pairs = value.context.pairs.filter { $0.value.word != item.word || $0.value.spelling != code }
        try apply(value) { try RimeLexicon.remove(item) }
    }

    var personal: ContextModel.DataSet { owner.contextModel.data }
    func edit(_ modify: (inout ContextModel.DataSet) -> Void) throws {
        var data = personal
        modify(&data)
        try owner.contextModel.replace(data)
        owner.controllers.allObjects.forEach { $0.refreshPersonalization() }
    }
    func backup(to url: URL) throws {
        let archive = try maintain { try Archive(rime: RimeLexicon.export(), learned: snapshot) }
        try LocalProfileFile.save(archive, at: url)
    }
    func read(from url: URL) throws -> Archive {
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard properties.isRegularFile == true, let size = properties.fileSize, size <= 100_000_000 else {
            throw CocoaError(.fileReadTooLarge)
        }
        let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url))
        guard archive.format == "GdmmIME.personal.v1" else { throw CocoaError(.fileReadCorruptFile) }
        try RimeLexicon.validate(archive.rime)
        try validate(archive.learned)
        return archive
    }
    func restore(_ archive: Archive) throws {
        guard archive.format == "GdmmIME.personal.v1" else { throw CocoaError(.fileReadCorruptFile) }
        try RimeLexicon.validate(archive.rime)
        try apply(archive.learned) { try RimeLexicon.replace(archive.rime) }
    }
    func clear() throws {
        let empty = Learned(context: .init(shortcuts: personal.shortcuts), choices: [:], suggestions: [:])
        try apply(empty) { try RimeLexicon.clear() }
    }
    private func validate(_ state: Learned) throws {
        _ = try state.context.validated()
        try RecentCandidateChoices.validate(state.choices)
        try owner.suggestions.validate(state.suggestions)
    }
    private func write(_ value: Learned) throws {
        try owner.contextModel.replace(value.context)
        try owner.candidateChoices.replace(value.choices)
        try owner.suggestions.replace(value.suggestions)
    }
    private func apply(_ value: Learned, changeEngine: () throws -> Void) throws {
        try validate(value)
        try maintain {
            let original = snapshot
            do {
                try write(value)
                try changeEngine()
            } catch {
                do { try write(original) } catch {
                    throw NSError(domain: "GdmmIME", code: 3, userInfo: [
                        NSLocalizedDescriptionKey: "词库写入和回退失败。请检查磁盘空间，并保留备份。"
                    ])
                }
                throw error
            }
        }
    }
    private func maintain<T>(_ operation: () throws -> T) throws -> T {
        try SquirrelInputController.prepareMaintenance(owner.controllers.allObjects)
        owner.contextModel.flush()
        owner.suggestions.flush()
        owner.candidateChoices.flush()
        defer { _ = owner.settings.applyPageSize() }
        return try operation()
    }
}
