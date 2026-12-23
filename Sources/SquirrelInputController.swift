//
//  SquirrelInputController.swift
//  Squirrel
//
//  Created by Leo Liu on 5/7/24.
//

// Adapted from rime/squirrel 1.1.2 (GPL-3.0) for 猫猫输入法, 2026-12-18.
// Local-only menu, one inline pinyin schema, focus handling and session cleanup.
import InputMethodKit
import Carbon

@objc(GdmmInputController)
final class SquirrelInputController: IMKInputController {
  // Shift controls only direct typing inside GdmmIME. Caps Lock belongs to macOS.
  private static var english = false
  static func resetDirectInput() { english = false }
  private var shiftDown: TimeInterval?
  private weak var client: IMKTextInput?
  private let rimeAPI: RimeApi_stdbool = rime_get_api_stdbool().pointee
  private var preedit: String = ""
  private var selRange: NSRange = .empty
  private var caretPos: Int = 0
  private var shiftHeld = false
  private var session: RimeSessionId = 0
  private var sessionPageSize = 0
  private var sessionSchema = ""
  private var context = InputContext()
  private struct Supplement {
    let text: String
    let label: String
    var page = 0
    var offset = 0
  }
  private var shortcut: Supplement?
  private var mixed = MixedInput()
  func clearContext() { context = InputContext() }

  // A composition begun in private mode stays private through its final
  // commit, even if learning is enabled before the user confirms the word.
  private var privateComposition = false
  private var inputSettings: CatSettings {
    var settings = NSApp.squirrelAppDelegate.settings
    if privateComposition { settings.privateMode = true }
    return settings
  }

  func refreshPersonalization() {
    dismissPredictions()
    if !preedit.isEmpty && session != 0 { rimeUpdate() }
  }

  func finishInputScheme() {
    if !preedit.isEmpty { commitComposition(client) }
    hidePalettes()
    clearContext()
    destroySession()
  }

  func privacyChanged() {
    // Recompose from the raw spelling with the new engine. Never let a
    // pre-existing session learn after a change to the privacy controls.
    let input = session == 0 ? "" : rimeAPI.get_input(session).map(String.init(cString:)) ?? ""
    clearContext()
    if !input.isEmpty, sessionSchema.hasSuffix("_quiet") {
      privateComposition = true
      refreshPersonalization()
      return
    }
    hidePalettes()
    destroySession()
    guard !input.isEmpty, client != nil else { return }
    createSession()
    guard session != 0 else { commit(string: input); return }
    guard rimeAPI.set_input(session, input) else { commit(string: input); return }
    rimeUpdate()
  }

  static func prepareMaintenance(_ controllers: [SquirrelInputController]) throws {
    guard controllers.allSatisfy({ $0.preedit.isEmpty }) else {
      throw NSError(domain: "GdmmIME", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "请先确认或取消正在输入的拼音。"])
    }
    for item in controllers {
      item.clearContext()
      item.hidePalettes()
      item.destroySession()
    }
  }
  private var expandedWindow: (firstPage: Int, rowLimit: Int)?
  private var candidatePage: (number: Int, isLast: Bool)?
  private var displayedIndices: [Int] = []
  private var displayedWords: [String] = []
  private var activeRowRange = 0..<0
  private var highlightedIndex = 0
  private var selectionSpelling: String?
  private var hasPromotedCandidate = false
  private var filteredActiveRow = false
  private var noRenderableCandidates = false
  private var glyphCoverage = CandidateGlyphCoverage()

  private struct Promotion {
    let first: (word: String, comment: String)
    let preferred: (word: String, comment: String)
    let index: Int
  }

  private struct CandidateRow {
    let number: Int
    let words: [String]
    let comments: [String]
  }

  // Kept only while the suggestion strip is visible in this client.
  private struct PredictionPage {
    let context: String
    let words: [String]
    let size: Int
    var page = 0
    var offset = 0
    var start: Int { page * size }
    var last: Bool { start + size >= words.count }
    var visible: [String] { Array(words.dropFirst(start).prefix(size)) }
  }
  private var predictions: PredictionPage?
  // Hold an invisible marked range while predictions are visible so macOS
  // apps (TextEdit, Electron, browsers, WeChat) do not move the caret on ←/→.
  private var predictionMarked = false

  private func isSameClient(_ old: IMKTextInput, _ next: IMKTextInput) -> Bool {
    if (old as AnyObject) === (next as AnyObject) { return true }
    return (old as AnyObject).isEqual(next)
  }

  private func bindClient(_ sender: Any?) {
    guard let next = sender as? IMKTextInput else { return }
    if client == nil && (!preedit.isEmpty || predictions != nil) {
      clearContext()
      preedit = ""
      hidePalettes()
      destroySession()
    }
    if let old = client, !isSameClient(old, next) {
      // A reused controller must never send the old preedit to the new host.
      if !preedit.isEmpty { commitComposition(old) }
      clearContext()
      hidePalettes()
      shiftDown = nil
      shiftHeld = false
      destroySession()
    }
    client = next
  }

  override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
    guard let event = event else { return false }
    let modifiers = event.modifierFlags
    bindClient(sender)
    if preedit.isEmpty { privateComposition = false }
    if event.type == .keyDown && preedit.isEmpty && !context.previous.isEmpty {
      let navigatingPredictions: Bool
      if let list = predictions, modifiers.intersection([.shift, .command, .option, .control]).isEmpty {
        switch Int(event.keyCode) {
        case kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow, kVK_Space,
             kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket:
          navigatingPredictions = true
        case kVK_PageUp, kVK_ANSI_Minus:
          navigatingPredictions = list.page > 0
        case kVK_PageDown, kVK_ANSI_Equal:
          navigatingPredictions = !list.last
        default:
          if let text = event.characters, let number = Int(text),
             (1...list.visible.count).contains(number) {
            navigatingPredictions = true
          } else {
            navigatingPredictions = false
          }
        }
      } else {
        navigatingPredictions = false
      }
      context.check(client?.selectedRange(), allowMarkOffset: predictionMarked)
      if context.previous.isEmpty && !navigatingPredictions { dismissPredictions() }
    }
    if event.type == .leftMouseDown || modifiers.contains(.capsLock) { clearContext() }
    if event.type == .flagsChanged {
      handleModifierChange(event)
      return false
    }
    // A mouse action or another key makes this a chord, even if IMK later
    // sends another flagsChanged event with Shift still down.
    shiftDown = nil
    if event.type == .keyDown {
      shiftHeld = modifiers.contains(.shift)
      if modifiers.contains(.capsLock) || event.keyCode == kVK_CapsLock {
        dismissPredictions()
        if !preedit.isEmpty { commitComposition(sender) }
        return false
      }
    }

    // Returning false passes the original event through to the application.
    var handled = false

    // A session caches its page size. Re-create only between compositions so
    // a setting change can never renumber candidates already on screen.
    if session == 0 || !rimeAPI.find_session(session) ||
        (preedit.isEmpty && (sessionPageSize != NSApp.squirrelAppDelegate.settings.pageSize ||
                            sessionSchema != NSApp.squirrelAppDelegate.settings.schema)) {
      createSession()
      if session == 0 {
        hidePalettes()
        return false
      }
    }

    switch event.type {
    case .leftMouseDown:
      commitComposition(sender)
    case .keyDown:
      if [kVK_UpArrow, kVK_DownArrow, kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket].contains(Int(event.keyCode)) {
        // Arrow events can also carry .function and .numericPad on macOS.
        // Only page a visible candidate list, never a transient 中/英 badge.
        guard modifiers.intersection([.shift, .command, .option, .control]).isEmpty,
              predictions != nil || !preedit.isEmpty,
              let panel = NSApp.squirrelAppDelegate.panel, panel.inputController === self,
              panel.isVisible else {
          dismissPredictions()
          return false
        }
        navigateCandidates(up: event.keyCode == kVK_UpArrow || event.keyCode == kVK_ANSI_LeftBracket)
        return true
      }
      if predictions != nil, handlePredictionKey(event) { return true }
      // Preserve application shortcuts, including the usual terminal control keys.
      if !modifiers.intersection([.command, .option]).isEmpty || Self.english ||
          (modifiers.contains(.control) && event.keyCode != kVK_ForwardDelete) {
        break
      }
      if handlePinyinSelection(event) { return true }

      let keyCode = event.keyCode
      var keyChars = event.charactersIgnoringModifiers
      let capitalModifiers = modifiers.isSubset(of: [.shift, .capsLock])
      if let code = keyChars?.first,
         (capitalModifiers && !code.isLetter) || (!capitalModifiers && !code.isASCII) {
        keyChars = event.characters
      }

      // translate osx keyevents to rime keyevents
      if let char = keyChars?.first {
        let rimeKeycode = SquirrelKeycode.osxKeycodeToRime(keycode: keyCode, keychar: char,
                                                           shift: modifiers.contains(.shift),
                                                           caps: modifiers.contains(.capsLock))
        if rimeKeycode != 0 {
          let rimeModifiers = SquirrelKeycode.osxModifiersToRime(modifiers: modifiers)
          handled = processKey(rimeKeycode, modifiers: rimeModifiers)
          rimeUpdate(preferEarlier: [kVK_LeftArrow, kVK_PageUp, kVK_ANSI_Minus, kVK_ANSI_LeftBracket].contains(Int(keyCode)))
        }
      }

    default:
      break
    }

    if !handled || event.keyCode == kVK_Escape { clearContext() }
    return handled
  }

  private func handleModifierChange(_ event: NSEvent) {
    let flags = event.modifierFlags
    let isDown = flags.contains(.shift)
    let wasDown = shiftHeld
    shiftHeld = isDown

    if flags.contains(.capsLock) {
      dismissPredictions()
      if !preedit.isEmpty { commitComposition(client) }
    }
    // Some IMK clients omit the physical key code. Prefer an explicit side
    // when supplied, otherwise infer a tap from the shift flag transition.
    let shiftEvent = event.keyCode == kVK_Shift || event.keyCode == 0 || event.keyCode == UInt16.max
    guard shiftEvent, flags.rawValue & UInt(NX_DEVICERSHIFTKEYMASK) == 0,
          flags.intersection([.command, .option, .control, .function, .capsLock]).isEmpty else {
      shiftDown = nil
      return
    }
    guard isDown != wasDown else { return }
    if isDown {
      shiftDown = event.timestamp
    } else {
      defer { shiftDown = nil }
      if let start = shiftDown, (0..<0.5).contains(event.timestamp - start) {
        toggleASCII()
      }
    }
  }

  func selectCandidate(_ index: Int, learn: Bool = true) -> Bool {
    guard displayedIndices.indices.contains(index) else { return false }
    let wordIndex = displayedIndices[index]
    if let list = predictions {
      guard list.words.indices.contains(wordIndex), client != nil,
            NSApp.squirrelAppDelegate.panel?.inputController === self else { return false }
      let word = list.words[wordIndex]
      commit(string: word)
      let delegate = NSApp.squirrelAppDelegate
      if inputSettings.canLearn && inputSettings.learnPredictions {
        delegate.suggestions.learn(previous: list.context, next: word)
      }
      showPredictions(after: list.context + word)
      return true
    }
    if wordIndex == -1, let shortcut {
      rimeAPI.clear_composition(session)
      commit(string: shortcut.text)
      clearContext()
      return true
    }
    let choice = learn ? selectionSpelling.map { ($0, displayedWords[index]) } : nil
    guard rimeAPI.select_candidate(session, wordIndex) else { return false }
    rimeUpdate(learning: choice)
    return true
  }

  // Leave the pinyin separator ('), paging keys (-, =, [ and ]) and Rime's
  // email/identifier patterns (@ and _) available during composition.
  private static let confirmingPunctuation: Set<String> = [
    ",", ".", "/", ";", "\\", "`", "!", "?", ":", "\"", "<", ">", "(", ")",
    "{", "}", "~", "^", "#", "$", "%", "&", "*", "+", "|"
  ]

  private func handlePinyinSelection(_ event: NSEvent) -> Bool {
    if noRenderableCandidates && !preedit.isEmpty &&
        event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty {
      if event.keyCode == kVK_Space {
        commitComposition(client)
        return true
      }
      if let key = event.characters, let number = Int(key), (1...sessionPageSize).contains(number) {
        return true
      }
    }
    guard predictions == nil, !preedit.isEmpty,
          let panel = NSApp.squirrelAppDelegate.panel, panel.inputController === self,
          panel.isVisible, displayedIndices.indices.contains(highlightedIndex) else { return false }
    let modifiers = event.modifierFlags.intersection([.shift, .command, .control, .option])
    if modifiers == .control && event.keyCode == kVK_ForwardDelete {
      guard inputSettings.canLearn,
            let selectionSpelling, displayedIndices[highlightedIndex] >= 0 else { return true }
      guard rimeAPI.delete_candidate(session, displayedIndices[highlightedIndex]) else { return false }
      let delegate = NSApp.squirrelAppDelegate
      let word = displayedWords[highlightedIndex]
      if inputSettings.inputScheme == .pinyin {
        delegate.candidateChoices.forget(spelling: selectionSpelling, word: word)
        delegate.contextModel.forget(after: context.previous, spelling: selectionSpelling, word: word)
      }
      rimeUpdate()
      return true
    }
    if hasPromotedCandidate || shortcut != nil {
      if modifiers.isEmpty && event.keyCode == kVK_Space {
        return selectCandidate(highlightedIndex, learn: false)
      }
      // Rime cannot see our reordering or extra candidates. Confirm the
      // highlighted item first, then let Rime translate the punctuation once.
      if (modifiers.isEmpty || modifiers == .shift), let mark = event.characters,
         Self.confirmingPunctuation.contains(mark) {
        _ = selectCandidate(highlightedIndex, learn: false)
        dismissPredictions()
        return false
      }
    }
    guard modifiers.isEmpty else { return false }
    if var custom = shortcut {
      switch Int(event.keyCode) {
      case kVK_PageUp, kVK_ANSI_Minus: _ = page(up: true); return true
      case kVK_PageDown, kVK_ANSI_Equal: _ = page(up: false); return true
      case kVK_LeftArrow, kVK_RightArrow:
        custom.offset = min(activeRowRange.count - 1, max(0, custom.offset + (event.keyCode == kVK_LeftArrow ? -1 : 1)))
        shortcut = custom
        displayShortcut(custom)
        return true
      default: break
      }
    }
    guard !event.isARepeat, let number = Int(event.characters ?? ""), (1...9).contains(number) else { return false }
    let index = activeRowRange.lowerBound + number - 1
    if activeRowRange.contains(index) { return selectCandidate(index) }
    // Let the visible numbering decide. Rime's original slots still include hidden words.
    return filteredActiveRow && number <= sessionPageSize
  }

  private func navigateCandidates(up: Bool) {
    guard let candidatePage else { return }
    if up && candidatePage.number == 0 {
      guard expandedWindow != nil else { return }
      expandedWindow = nil
    } else if !up && expandedWindow == nil && !candidatePage.isLast {
      expandedWindow = (candidatePage.number, NSApp.squirrelAppDelegate.settings.expandedRows)
      if !page(up: false) { expandedWindow = nil }
      return
    } else {
      _ = page(up: up)
      return
    }

    if let predictions {
      displayPredictions(predictions)
    } else if let shortcut {
      displayShortcut(shortcut)
    } else {
      rimeUpdate()
    }
  }

  func page(up: Bool) -> Bool {
    if var list = predictions {
      guard up ? list.page > 0 : !list.last else { return false }
      list.page += up ? -1 : 1
      list.offset = 0
      displayPredictions(list)
      return true
    }
    if var custom = shortcut {
      guard up ? custom.page > 0 : candidatePage?.isLast == false else { return false }
      custom.page += up ? -1 : 1
      custom.offset = 0
      shortcut = custom
      displayShortcut(custom)
      return true
    }
    let handled = rimeAPI.change_page(session, up)
    if handled {
      rimeUpdate(preferEarlier: up)
    }
    return handled
  }

  func moveCaret(forward: Bool) -> Bool {
    let currentCaretPos = rimeAPI.get_caret_pos(session)
    guard let input = rimeAPI.get_input(session) else { return false }
    if forward {
      if currentCaretPos <= 0 {
        return false
      }
      rimeAPI.set_caret_pos(session, currentCaretPos - 1)
    } else {
      let inputStr = String(cString: input)
      if currentCaretPos >= inputStr.utf8.count {
        return false
      }
      rimeAPI.set_caret_pos(session, currentCaretPos + 1)
    }
    rimeUpdate()
    return true
  }

  override func recognizedEvents(_ sender: Any!) -> Int {
    return Int(NSEvent.EventTypeMask.Element(arrayLiteral: .keyDown, .flagsChanged, .leftMouseDown).rawValue)
  }

  override func activateServer(_ sender: Any!) {
    clearContext()
    NSApp.squirrelAppDelegate.panel?.inputController?.dismissPredictions()
    bindClient(sender)
    shiftHeld = false
    shiftDown = nil
    preedit = ""
    resetCandidateLayout()
  }

  override func mouseDown(onCharacterIndex index: Int, coordinate point: NSPoint,
                          withModifier flags: Int, continueTracking tracking: UnsafeMutablePointer<ObjCBool>!,
                          client sender: Any!) -> Bool {
    tracking?.pointee = false
    shiftDown = nil
    commitComposition(sender)
    return false
  }

  override init!(server: IMKServer!, delegate: Any!, client: Any!) {
    self.client = client as? IMKTextInput
    super.init(server: server, delegate: delegate, client: client)
    NSApp.squirrelAppDelegate.controllers.add(self)
    createSession()
  }

#if FRONTEND_TEST
  // IMK's designated initializer accepts only a macOS client proxy.
  @objc init(testEditor: IMKTextInput) {
    self.client = testEditor
    super.init()
    NSApp.squirrelAppDelegate.controllers.add(self)
    createSession()
  }

  @objc func visibleWords() -> [String] {
    Array(displayedWords[activeRowRange])
  }
#endif

  override func deactivateServer(_ sender: Any!) {
    shiftDown = nil
    shiftHeld = false
    commitComposition(sender)
    client = nil
  }

  override func hidePalettes() {
    predictions = nil
    if predictionMarked {
      predictionMarked = false
      if preedit.isEmpty {
        client?.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: .empty)
      }
    }
    resetCandidateLayout()
    if let panel = NSApp.squirrelAppDelegate.panel, panel.inputController === self {
      panel.hide()
      panel.inputController = nil
    }
    super.hidePalettes()
  }

  override func commitComposition(_ sender: Any!) {
    defer { clearContext() }
    if client == nil { self.client = sender as? IMKTextInput }
    hidePalettes()
    guard session != 0, let input = rimeAPI.get_input(session) else { return }
    let raw = String(cString: input)
    rimeAPI.clear_composition(session)
    // Preserve already selected segments if focus changes mid-sentence.
    let converted = selRange.location != NSNotFound && selRange.location > 0 && !preedit.isEmpty
    if !raw.isEmpty { commit(string: converted ? preedit : raw) }
  }

  override func menu() -> NSMenu! {
    let menu = NSMenu()
    let selected = NSApp.squirrelAppDelegate.settings.inputScheme
    for scheme in InputScheme.allCases {
      // Keep scheme actions at the root of the InputMethodKit command menu.
      let action: Selector
      switch scheme {
      case .pinyin: action = #selector(selectPinyin(_:))
      case .wubi: action = #selector(selectWubi(_:))
      case .mixed: action = #selector(selectMixed(_:))
      }
      let item = NSMenuItem(title: scheme.title, action: action, keyEquivalent: "")
      item.target = self
      item.state = selected == scheme ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let toggle = NSMenuItem(title: Self.english ? "切换到中文" : "切换到英文",
                            action: #selector(toggleASCII), keyEquivalent: "")
    toggle.target = self
    menu.addItem(toggle)
    let privacy = NSMenuItem(title: "无痕输入", action: #selector(togglePrivacy), keyEquivalent: "")
    privacy.state = NSApp.squirrelAppDelegate.settings.privateMode ? .on : .off
    privacy.target = self
    menu.addItem(privacy)
    let settings = NSMenuItem(title: "偏好设置…", action: #selector(openPreferences), keyEquivalent: "")
    settings.target = self
    menu.addItem(settings)
    return menu
  }

  @objc private func selectPinyin(_ command: Any?) { selectInputScheme(.pinyin) }

  @objc private func selectWubi(_ command: Any?) { selectInputScheme(.wubi) }

  @objc private func selectMixed(_ command: Any?) { selectInputScheme(.mixed) }

  private func selectInputScheme(_ scheme: InputScheme) {
    let delegate = NSApp.squirrelAppDelegate
    var settings = delegate.settings
    settings.inputScheme = scheme
    delegate.updateSettings(settings)
  }

  @objc private func togglePrivacy() {
    let delegate = NSApp.squirrelAppDelegate
    var value = delegate.settings
    value.privateMode.toggle()
    delegate.updateSettings(value)
  }

  @objc private func openPreferences() {
    NSApp.squirrelAppDelegate.showPreferences()
  }

  func dismissPredictions() {
    if predictions != nil { hidePalettes() }
  }

  @objc private func toggleASCII() {
    commitComposition(client)
    Self.english.toggle()
    guard let panel = NSApp.squirrelAppDelegate.panel, let client else { return }
    panel.position = insertionRect(client)
    panel.level = .init(max(NSWindow.Level.floating.rawValue, Int(client.windowLevel()) + 1))
    panel.inputController = self
    panel.rowStarts = []
    panel.numberedCandidates = 0..<0
    panel.updateStatus(long: Self.english ? "英文" : "中文", short: Self.english ? "英" : "中")
    panel.update(preedit: "", selRange: .empty, caretPos: 0, candidates: [], comments: [],
                 labels: [], highlighted: 0, page: 0, lastPage: true, update: true)
  }

  override func inputControllerWillClose() {
    hidePalettes()
    destroySession()
    super.inputControllerWillClose()
  }

  deinit {
    destroySession()
  }
}

private extension SquirrelInputController {
  func resetCandidateLayout() {
    expandedWindow = nil
    candidatePage = nil
    displayedIndices = []
    displayedWords = []
    activeRowRange = 0..<0
    highlightedIndex = 0
    selectionSpelling = nil
    hasPromotedCandidate = false
    filteredActiveRow = false
    noRenderableCandidates = false
    shortcut = nil
    mixed = MixedInput()
  }

  func showPredictions(after text: String) {
    let delegate = NSApp.squirrelAppDelegate
    guard delegate.settings.predictions, !Self.english, client != nil else { return }
    let context = String(text.suffix(6))
    let size = delegate.settings.pageSize
    let limit = max(27, size * delegate.settings.expandedRows)
    var seen: Set<String> = []
    let personal = inputSettings.contextual && !inputSettings.privateMode
        ? delegate.contextModel.suggestions(after: self.context.previous) : []
    let builtin = delegate.suggestions.suggestions(after: context, limit: limit,
                                                   personalized: !inputSettings.privateMode)
    let font = inputSettings.appearance.font
    let words = Array((personal + builtin).filter {
      seen.insert($0).inserted && glyphCoverage.supports($0, font: font)
    }.prefix(limit))
    guard !words.isEmpty else { return }
    displayPredictions(PredictionPage(context: context, words: words, size: size))
  }

  private func displayPredictions(_ list: PredictionPage) {
    predictions = list
    if !predictionMarked && preedit.isEmpty {
      predictionMarked = true
      // Match show(preedit:) by styling the placeholder and placing the caret at
      // its end so Chromium/Electron hosts (e.g. Antigravity) keep the caret visible.
      let range = NSRange(location: 0, length: 1)
      let attrs = mark(forStyle: kTSMHiliteSelectedRawText, at: range) as? [NSAttributedString.Key: Any] ?? [:]
      let placeholder = NSAttributedString(string: "\u{200B}", attributes: attrs)
      client?.setMarkedText(placeholder, selectionRange: NSRange(location: 1, length: 0), replacementRange: .empty)
    }
    let words = list.visible
    let highlighted = min(max(0, words.count - 1), max(0, list.offset))
    let hints = words.indices.map { $0 == 0 ? "联想" : "" }
    showCandidateRows(candidates: words, comments: hints, labels: [], highlighted: highlighted,
                      page: list.page, lastPage: list.last, pageSize: list.size) { start in
      list.words.dropFirst(start).prefix(list.size).map { ($0, "") }
    }
  }

  func handlePredictionKey(_ event: NSEvent) -> Bool {
    // Never convert Space, Return or application shortcuts to a prediction.
    // Ordinary letters dismiss it and still reach Rime below.
    if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
       NSApp.squirrelAppDelegate.panel?.inputController === self,
       NSApp.squirrelAppDelegate.panel?.isVisible == true {
      switch Int(event.keyCode) {
      case kVK_Escape:
        dismissPredictions()
        return true
      case kVK_LeftArrow, kVK_RightArrow:
        guard var list = predictions else { break }
        let count = list.visible.count
        guard count > 0 else { break }
        list.offset = min(count - 1, max(0, list.offset + (event.keyCode == kVK_LeftArrow ? -1 : 1)))
        displayPredictions(list)
        return true
      case kVK_Space:
        guard let list = predictions else { break }
        let count = list.visible.count
        guard count > 0 else { break }
        let offset = min(count - 1, max(0, list.offset))
        if selectCandidate(activeRowRange.lowerBound + offset) { return true }
      case kVK_PageUp, kVK_ANSI_Minus:
        if page(up: true) { return true }
      case kVK_PageDown, kVK_ANSI_Equal:
        if page(up: false) { return true }
      default:
        if let text = event.characters, let number = Int(text),
           number > 0, number <= (predictions?.visible.count ?? 0) {
          if event.isARepeat { return true }
          if selectCandidate(activeRowRange.lowerBound + number - 1) { return true }
        }
      }
    }
    dismissPredictions()
    return false
  }

  func createSession() {
    let settings = NSApp.squirrelAppDelegate.settings
    let next = settings.newSession()
    destroySession()
    session = next
    sessionPageSize = settings.pageSize
    sessionSchema = settings.schema
  }

  func destroySession() {
    if session != 0 {
      _ = rimeAPI.destroy_session(session)
      session = 0
    }
  }

  func processKey(_ rimeKeycode: UInt32, modifiers rimeModifiers: UInt32) -> Bool {
    rimeAPI.process_key(session, Int32(rimeKeycode), Int32(rimeModifiers))
  }

  func rimeConsumeCommittedText() -> String? {
    var commitText = RimeCommit.rimeStructInit()
    guard rimeAPI.get_commit(session, &commitText) else { return nil }
    defer { _ = rimeAPI.free_commit(&commitText) }
    guard let text = commitText.text else { return nil }
    let committed = String(cString: text)
    commit(string: committed)
    return committed
  }

  private func candidateContext(font: NSFont, preferEarlier: Bool) -> RimeContext_stdbool? {
    var ctx = RimeContext_stdbool.rimeStructInit()
    guard rimeAPI.get_context(session, &ctx) else { return nil }

    func hasRenderableWord() -> Bool {
      (0..<Int(ctx.menu.num_candidates)).contains { index in
        guard let text = ctx.menu.candidates[index].text else { return false }
        return glyphCoverage.supports(String(cString: text), font: font)
      }
    }

    if ctx.menu.num_candidates == 0 || hasRenderableWord() { return ctx }
    let original = Int(ctx.menu.page_no) * Int(ctx.menu.page_size) + Int(ctx.menu.highlighted_candidate_index)
    // Skip pages made entirely of missing glyphs. Bound the work for long lists.
    for backward in [preferEarlier, !preferEarlier] {
      for _ in 0..<12 {
        guard rimeAPI.change_page(session, backward) else { break }
        _ = rimeAPI.free_context(&ctx)
        ctx = RimeContext_stdbool.rimeStructInit()
        guard rimeAPI.get_context(session, &ctx) else { return nil }
        if hasRenderableWord() { return ctx }
      }
      if rimeAPI.highlight_candidate(session, original) {
        _ = rimeAPI.free_context(&ctx)
        ctx = RimeContext_stdbool.rimeStructInit()
        guard rimeAPI.get_context(session, &ctx) else { return nil }
      }
    }
    return ctx
  }

  func rimeUpdate(learning: (spelling: String, word: String)? = nil, preferEarlier: Bool = false) {
    let delegate = NSApp.squirrelAppDelegate
    let settings = inputSettings
    let previous = context.previous
    let spelling = selectionSpelling
    let committed = rimeConsumeCommittedText()
    if settings.canLearn && settings.inputScheme == .pinyin {
      if let learning, committed == learning.word {
        delegate.candidateChoices.record(spelling: learning.spelling, word: learning.word)
      }
      if settings.contextual, settings.predictions, settings.learnPredictions,
         let committed, let spelling {
        delegate.contextModel.observe(after: previous, spelling: spelling, word: committed)
      }
    }

    noRenderableCandidates = false
    let font = settings.appearance.font
    if var ctx = candidateContext(font: font, preferEarlier: preferEarlier) {
      // update preedit text
      let preedit = ctx.composition.preedit.map({ String(cString: $0) }) ?? ""

      defer { _ = rimeAPI.free_context(&ctx) }
      // Rime counts UTF-8 bytes. AppKit counts UTF-16 units.
      func position(_ byte: Int32) -> String.Index {
        let bytes = preedit.utf8
        let offset = max(0, min(Int(byte), bytes.count))
        return String.Index(bytes.index(bytes.startIndex, offsetBy: offset), within: preedit) ?? preedit.startIndex
      }
      let start = position(ctx.composition.sel_start)
      let end = max(start, position(ctx.composition.sel_end))
      let caretPos = position(ctx.composition.cursor_pos)

      let markedSelection = NSRange(start..<end, in: preedit)
      show(preedit: preedit, selRange: markedSelection, caretPos: caretPos.utf16Offset(in: preedit))

      // update candidates
      let numCandidates = Int(ctx.menu.num_candidates)
      guard numCandidates > 0 else {
        if NSApp.squirrelAppDelegate.panel?.inputController === self { hidePalettes() }
        if preedit.isEmpty, let committed { showPredictions(after: committed) }
        return
      }
      var candidates = [String]()
      var comments = [String]()
      for i in 0..<numCandidates {
        let candidate = ctx.menu.candidates[i]
        candidates.append(candidate.text.map { String(cString: $0) } ?? "")
        comments.append(candidate.comment.map { String(cString: $0) } ?? "")
      }
      var labels = [String]()
      if let select_keys = ctx.menu.select_keys {
        labels = String(cString: select_keys).map { String($0) }
      } else if let select_labels = ctx.select_labels {
        let pageSize = Int(ctx.menu.page_size)
        for i in 0..<pageSize {
          labels.append(select_labels[i].map { String(cString: $0) } ?? "")
        }
      }
      let page = Int(ctx.menu.page_no)
      let lastPage = ctx.menu.is_last_page

      selectionSpelling = nil
      var preserved: String?
      let firstRenderable = candidates.first { glyphCoverage.supports($0, font: font) }
      if ctx.composition.sel_start == 0, let raw = rimeAPI.get_input(session) {
        let spelling = String(cString: raw)
        if rimeAPI.get_caret_pos(session) == spelling.utf8.count {
          if RecentCandidateChoices.accepts(spelling) {
            selectionSpelling = spelling
            if settings.inputScheme != .wubi { mixed.observe(spelling: spelling, first: firstRenderable) }
          } else if page == 0, settings.inputScheme != .wubi, let firstRenderable {
            preserved = mixed.suggestion(raw: spelling, engine: firstRenderable)
          }
        }
      } else {
        mixed = MixedInput()
      }
      shortcut = nil
      if let spelling = selectionSpelling, !settings.privateMode, let text = delegate.contextModel.data.shortcuts[spelling],
         glyphCoverage.supports(text, font: font) {
        shortcut = Supplement(text: text, label: "短语")
      } else if let preserved, glyphCoverage.supports(preserved, font: font) {
        shortcut = Supplement(text: preserved, label: "混输")
      }
      if let shortcut { displayShortcut(shortcut); return }
      let promotion = selectionSpelling.flatMap { spelling -> String? in
        guard settings.inputScheme == .pinyin else { return nil }
        if settings.contextual {
          if !settings.privateMode,
             let word = delegate.contextModel.suggestions(after: context.previous, spelling: spelling).first {
            return RecentCandidateChoices.id(word)
          }
          if let word = ContextModel.hint(after: context.suffix, spelling: spelling) {
            return RecentCandidateChoices.id(word)
          }
        }
        return settings.privateMode ? nil : delegate.candidateChoices.preferredID(for: spelling)
      }.flatMap { findPromotion(candidateID: $0, font: font) }

      let pageSize = Int(ctx.menu.page_size)
      showCandidateRows(candidates: candidates, comments: comments, labels: labels,
                        highlighted: Int(ctx.menu.highlighted_candidate_index),
                        page: page, lastPage: lastPage, pageSize: pageSize,
                        promotion: promotion, preferEarlier: preferEarlier) { start in
        self.engineCandidates(start: start, count: pageSize)
      }
    } else {
      hidePalettes()
    }
  }

  // A shortcut is an extra candidate, not a replacement for an engine item.
  // Offset following rows by one, preserving every Rime word and page boundary.
  private func displayShortcut(_ item: Supplement) {
    let size = sessionPageSize
    func row(_ start: Int) -> [(word: String, comment: String)] {
      if start == 0 { return [(item.text, item.label)] + engineCandidates(start: 0, count: size - 1) }
      return engineCandidates(start: start - 1, count: size)
    }
    let active = row(size * item.page)
    guard !active.isEmpty else { return }
    let last = engineCandidates(start: size * (item.page + 1) - 1, count: 1).isEmpty
    let font = inputSettings.appearance.font
    let renderable = active.indices.filter { glyphCoverage.supports(active[$0].word, font: font) }
    let highlighted = renderable.isEmpty ? 0 : renderable[min(renderable.count - 1, item.offset)]
    showCandidateRows(candidates: active.map { $0.word }, comments: active.map { $0.comment },
                      labels: [], highlighted: highlighted, page: item.page,
                      lastPage: last, pageSize: size, loadRow: row)
  }

  private func findPromotion(candidateID: String, font: NSFont) -> Promotion? {
    var iterator = RimeCandidateListIterator()
    guard rimeAPI.candidate_list_begin(session, &iterator) else { return nil }
    defer { rimeAPI.candidate_list_end(&iterator) }
    var first: (word: String, comment: String)?
    // Bound the work even for an input with a very large candidate list.
    for index in 0..<72 {
      guard rimeAPI.candidate_list_next(&iterator), let text = iterator.candidate.text else { break }
      let word = String(cString: text)
      let item = (word, iterator.candidate.comment.map { String(cString: $0) } ?? "")
      if RecentCandidateChoices.id(word) == candidateID && glyphCoverage.supports(word, font: font) {
        return first.map { Promotion(first: $0, preferred: item, index: index) }
      }
      if first == nil { first = item }
    }
    return nil
  }

  func engineCandidates(start: Int, count: Int) -> [(word: String, comment: String)] {
    var iterator = RimeCandidateListIterator()
    guard let firstIndex = Int32(exactly: start),
          rimeAPI.candidate_list_from_index(session, &iterator, firstIndex) else { return [] }
    defer { rimeAPI.candidate_list_end(&iterator) }
    var candidates: [(String, String)] = []
    for _ in 0..<count {
      guard rimeAPI.candidate_list_next(&iterator), let text = iterator.candidate.text else { break }
      candidates.append((String(cString: text), iterator.candidate.comment.map { String(cString: $0) } ?? ""))
    }
    return candidates
  }

  func commit(string: String) {
    guard let client = client else { return }
    preedit = ""
    predictionMarked = false
    client.insertText(string, replacementRange: .empty)
    if inputSettings.contextual && !inputSettings.privateMode {
      context.append(string, selection: client.selectedRange())
    }
    hidePalettes()
  }

  func show(preedit: String, selRange: NSRange, caretPos: Int) {
    guard let client = client else { return }
    if preedit.isEmpty && self.preedit.isEmpty { return }
    if self.preedit == preedit && self.caretPos == caretPos && self.selRange == selRange {
      return
    }

    self.preedit = preedit
    self.caretPos = caretPos
    self.selRange = selRange

    let start = selRange.location
    let attrString = NSMutableAttributedString(string: preedit)
    if start > 0 {
      let attrs = mark(forStyle: kTSMHiliteConvertedText, at: NSRange(location: 0, length: start)) as? [NSAttributedString.Key: Any] ?? [:]
      attrString.setAttributes(attrs, range: NSRange(location: 0, length: start))
    }
    let remainingRange = NSRange(location: start, length: preedit.utf16.count - start)
    let attrs = mark(forStyle: kTSMHiliteSelectedRawText, at: remainingRange) as? [NSAttributedString.Key: Any] ?? [:]
    attrString.setAttributes(attrs, range: remainingRange)
    client.setMarkedText(attrString, selectionRange: NSRange(location: caretPos, length: 0), replacementRange: .empty)
  }

  private func showCandidateRows(candidates: [String], comments: [String], labels: [String], highlighted: Int,
                         page: Int, lastPage: Bool, pageSize: Int,
                         promotion: Promotion? = nil, preferEarlier: Bool = false,
                         loadRow: (Int) -> [(word: String, comment: String)]) {
    guard let client = client else { return }
    candidatePage = (page, lastPage)
    let activeRow = CandidateRow(number: page, words: candidates, comments: comments)
    var rows = [activeRow]
    if let window = expandedWindow {
      func row(at number: Int) -> CandidateRow? {
        let values = loadRow(number * pageSize)
        guard !values.isEmpty else { return nil }
        return CandidateRow(number: number, words: values.map { $0.word }, comments: values.map { $0.comment })
      }
      // Keep the window in place until the highlighted row moves beyond it.
      var first = min(page, max(window.firstPage, page - window.rowLimit + 1))
      rows = (first..<page).compactMap { row(at: $0) } + [activeRow]
      if !lastPage {
        for number in (page + 1)..<(first + window.rowLimit) {
          guard let next = row(at: number) else { break }
          rows.append(next)
        }
      }
      // At the end of the list, use preceding rows to fill available space.
      while rows.count < window.rowLimit && first > 0 {
        guard let previous = row(at: first - 1) else { break }
        rows.insert(previous, at: 0)
        first -= 1
      }
      expandedWindow?.firstPage = first
    }

    var words: [String] = []
    var hints: [String] = []
    var rowStarts: Set<Int> = []
    let font = inputSettings.appearance.font
    var selected: Int?
    var earlier: Int?
    var later: Int?
    displayedIndices = []
    for row in rows {
      let offset = words.count
      let start = row.number * pageSize
      for index in row.words.indices {
        let engineIndex = start + index
        let candidate: (index: Int, word: String, comment: String)
        if let promotion, engineIndex == 0 {
          candidate = (promotion.index, promotion.preferred.word, promotion.preferred.comment)
        } else if let promotion, engineIndex == promotion.index {
          candidate = (0, promotion.first.word, promotion.first.comment)
        } else {
          candidate = (engineIndex - (shortcut == nil ? 0 : 1), row.words[index], row.comments[index])
        }
        guard glyphCoverage.supports(candidate.word, font: font) else { continue }
        if row.number == page {
          if index == highlighted { selected = words.count }
          else if index < highlighted { earlier = words.count }
          else if later == nil { later = words.count }
        }
        displayedIndices.append(candidate.index)
        words.append(candidate.word)
        hints.append(candidate.comment)
      }
      if offset > 0 && offset < words.count { rowStarts.insert(offset) }
      if row.number == page { activeRowRange = offset..<words.count }
    }
    guard let selection = selected ?? (preferEarlier ? earlier ?? later : later ?? earlier) else {
      hidePalettes()
      noRenderableCandidates = true
      return
    }
    filteredActiveRow = activeRowRange.count < candidates.count
    if selected == nil && promotion == nil && shortcut == nil && predictions == nil {
      // Rime handles Space and punctuation, so its selection must also skip the hidden word.
      _ = rimeAPI.highlight_candidate(session, displayedIndices[selection])
    }
    displayedWords = words
    highlightedIndex = selection
    hasPromotedCandidate = promotion != nil
    if let panel = NSApp.squirrelAppDelegate.panel {
      if panel.inputController !== self { panel.inputController?.dismissPredictions() }
      panel.position = insertionRect(client)
      panel.level = .init(max(NSWindow.Level.floating.rawValue, Int(client.windowLevel()) + 1))
      panel.inputController = self
      panel.rowStarts = rowStarts
      panel.numberedCandidates = activeRowRange
      panel.update(preedit: "", selRange: .empty, caretPos: 0, candidates: words, comments: hints, labels: labels,
                   highlighted: highlightedIndex, page: page, lastPage: lastPage, update: true)
    }
  }

  func insertionRect(_ client: IMKTextInput) -> NSRect {
    var rect = NSRect.zero
    client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
    guard rect != .zero, rect.height.isFinite, rect.width.isFinite,
          NSScreen.screens.contains(where: { $0.frame.contains(rect.origin) }) else {
      return NSRect(origin: NSEvent.mouseLocation, size: .zero)
    }
    return rect
  }
}
