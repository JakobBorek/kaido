import AppKit
import ShellUI
import WingsuitCore

/// "Kaido, dictate the following", or ⌥D in any app. What the user says is collected in the box, however long they stop to
/// think, and written where their cursor is once they say "Kaido, stop dictating" or press ⌥D again. No task begins, no model
/// is asked, and nothing leaves the Mac.
extension AppCoordinator {
  func toggleDictation(at time: MonotonicTime = .now()) {
    if state.isDictating { return finishDictation() }
    if !canListen, dependencies.permissions.status(of: .microphone) == .granted {
      dependencies.voice.willListen(since: time)
    }
    beginDictation()
  }

  func beginDictation(_ opening: Dictation.Opening = Dictation.Opening()) {
    guard !state.isDictating else { return }
    let words = opening.words
    guard isSessionActive, ready, !budgetBlocksInput, state.reviews.isEmpty else {
      return play(.stop)
    }
    guard dependencies.permissions.status(of: .microphone) == .granted else {
      openBar()
      state.problem = "Allow microphone access in Settings to use dictation."
      return
    }
    if demonstrating { endDemonstration() }
    // Whatever is under way waits, so it doesn't click into something else meanwhile.
    let running = state.tasks.filter {
      $0.state.isRunning || $0.state == .paused(.listening)
    }.map(\.id)
    waitingForDictation = running
    if !running.isEmpty {
      Task { [agent] in for id in running { await agent.pause(id, reason: .userPaused) } }
    }
    wasHiddenBeforeDictation = !state.isVisible
    dictation = Dictation()
    names.forEach { $0.cancel() }
    names = []
    if !words.isEmpty { _ = dictation.hear(words, isCommon: isCommon) }
    state.dictated = dictation.ending()
    state.isDictating = true
    (openingUtterance, isPolished) = (nil, opening.isPolished)
    (state.dictationPlace, state.isPlaceReady, state.leavesOthersOut) = (nil, false, false)
    if let place = opening.place { prepare(place) }
    (state.reply, state.said, state.heard, state.problem) = (nil, nil, nil, nil)
    dependencies.session.setDictating(true)
    stopSpeaking()
    expect {
      // "Click sent" is just a sentence now, and a pause is for thinking.
      $0.buttons = []
      $0.isDictating = true
    }
    if canListen { play(.listen) } else { startTalking() }
  }

  /// "Go to the prompt box and start dictating": they dictate, and meanwhile the cursor gets there.
  func prepare(_ place: String) {
    placing?.cancel()
    (state.dictationPlace, state.isPlaceReady) = (place, false)
    placing = Task { [weak self] in
      guard let self else { return false }
      var isThere = await self.focusField(place)
      if !isThere, !Task.isCancelled {
        let id = await self.agent.submit(
          TaskRequest(
            text:
              "Put the text cursor into \(place), so that a text can be typed there in a moment. If it isn't on the screen, open the app or the page first. Don't type, send or change anything.",
            origin: .voice, placement: .newTask))
        self.placingTask = id
        let deadline = MonotonicTime.now() + .seconds(45)
        while !Task.isCancelled, .now() < deadline {
          guard let task = self.state.tasks.first(where: { $0.id == id }) else { break }
          if case .finished = task.state { isThere = true }
          if task.state.isTerminal { break }
          try? await Task.sleep(for: .milliseconds(60))
        }
        self.placingTask = nil
      }
      if !Task.isCancelled { self.state.isPlaceReady = isThere }
      return isThere
    }
  }

  /// The field everybody means by "the prompt box" is the big one at the bottom of the window in front. That needs no model.
  private func focusField(_ place: String) async -> Bool {
    let words = place.lowercased()
    guard Dictation.fields.contains(words) else { return false }
    let reader = dependencies.accessibility
    if let focused = await reader.focusedElement(), focused.isEditable, !focused.isSecure,
      focused.frame.height > 28 || words != "chat"
    {
      return true
    }
    guard
      let screen = try? await reader.snapshot(
        AXSnapshotOptions(target: .frontmostApp, allowsCached: true)),
      let field = screen.elements.filter({ $0.isEditable && $0.isEnabled && !$0.isSecure })
        .max(by: { ($0.frame.maxY, $0.frame.width) < ($1.frame.maxY, $1.frame.width) })
    else { return false }
    return (try? await dependencies.accessibilityActions.focus(field.id)) != nil
  }

  /// The microphone is red with the word itself, and off once it's clear that nothing follows.
  func hearsMute(_ update: TranscriptUpdate) -> Bool {
    let isMeant = MuteWish.isMeant(by: update.text)
    if state.mayMute != isMeant { state.mayMute = isMeant }
    if isMeant, update.isFinal { muteByVoice() }
    return isMeant
  }

  /// "Kaido, mute." What's under way goes on.
  func muteByVoice() {
    guard canListen, !state.isMuted else { return }
    mute()
    play(.stop)
  }

  /// The last words may still be on their way: whoever presses the shortcut has finished speaking.
  func finishDictation(hiding: Bool = false) {
    guard state.isDictating, dictationEnd == nil else { return }
    let hides = hiding || wasHiddenBeforeDictation
    dictationEnd = Task { [weak self, voice = dependencies.voice, lastWords] in
      // The end of the last word is still on its way from the microphone.
      try? await Task.sleep(for: .milliseconds(180))
      let deadline = MonotonicTime.now() + lastWords
      await voice.finishSentence()
      // What it has read arrives here a moment later.
      try? await Task.sleep(for: .milliseconds(60))
      while let self, self.state.transcript != nil, .now() < deadline, !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(20))
      }
      guard let self, !Task.isCancelled else { return }
      self.takeUnfinishedWords()
      await self.writeDictation(hiding: hides)
    }
  }

  /// The recognizer never said that this was the end of the sentence. What it had read by then still belongs to the text.
  private func takeUnfinishedWords() {
    guard let update = state.transcript, !update.isFinal, !update.text.isEmpty else { return }
    _ = dictation.hear(withoutOrder(update.text, update), isCommon: isCommon)
    state.dictated = dictation.text
  }

  /// Writes all of it and then does what was asked for in the same breath: "stop dictating and send it".
  private func writeDictation(hiding: Bool, then wish: String = "") async {
    var text = dictation.text
    var next = wish
    // The cursor may still be on its way there.
    if let placing, !text.isEmpty {
      let isThere = await placing.value
      guard !Task.isCancelled else { return }
      self.placing = nil
      if !isThere, let place = state.dictationPlace {
        _ = keep(text, "I couldn’t get to \(place).")
        dictation = Dictation()
        return endDictation()
      }
    }
    text = await withNames(text)
    guard !Task.isCancelled else { return }
    if isPolished, !text.isEmpty, let polish {
      state.dictationPlace = nil
      state.isPolishing = true
      text = (try? await polish(text)) ?? text
      state.isPolishing = false
      guard !Task.isCancelled else { return }
    }
    let isWritten = await write(text, isSent: SendWish.rest(after: wish) != nil)
    guard !Task.isCancelled else { return }
    // Right behind the last letter, before anything else is thought about.
    if isWritten, let rest = SendWish.rest(after: wish), await sendOff() { next = rest }
    // It's in the app, or in the box with a word about why it isn't.
    dictation = Dictation()
    endDictation()
    if isWritten, !text.isEmpty { play(.success) }
    if hiding, isWritten, next.isEmpty { return minimize() }
    if isWritten, !next.isEmpty { submit(next) }
  }

  /// "Maskinada" is "Mas Que Nada". Asked as soon as the sentence is over, so nobody waits for it at the end. Only for those who want it, because the
  /// sentence goes to the model.
  private func askForNames(_ words: [WordsByEar], in sentence: String) {
    guard dependencies.settings.current.checksNames, let lookUp, names.count < 24 else { return }
    // Mumbled, and all the same the same word each time.
    let unknown = words.filter { part in
      !part.again.isEmpty || !part.heard.split(separator: " ").allSatisfy { isCommon(String($0)) }
    }
    guard !unknown.isEmpty else { return }
    let about = String(sentence.suffix(1200))
    names.append(Task { (try? await lookUp(unknown, about)) ?? [:] })
  }

  /// What was found once is known from then on, without asking anybody.
  private func withNames(_ text: String) async -> String {
    let asked = names
    names = []
    guard !asked.isEmpty else { return text }
    state.isPolishing = true
    defer { state.isPolishing = false }
    let found = await withTaskGroup(of: [String: String]?.self) { group in
      for one in asked { group.addTask { await one.value } }
      group.addTask {
        try? await Task.sleep(for: .seconds(5))
        return nil
      }
      var (all, open): ([String: String], Int) = ([:], asked.count)
      while open > 0, let next = await group.next() {
        guard let next else { break }
        all.merge(next) { first, _ in first }
        open -= 1
      }
      group.cancelAll()
      return all
    }
    asked.forEach { $0.cancel() }
    guard !found.isEmpty else { return text }
    dependencies.settings.update { settings in
      for (heard, name) in found where settings.vocabulary.count < 300 {
        settings.vocabulary.append(VocabularyWord(text: name, heardAs: [heard.lowercased()]))
      }
    }
    return Vocabulary(found.map { VocabularyWord(text: $0.value, heardAs: [$0.key.lowercased()]) })
      .corrected(text)
  }

  /// "… and click send."
  private func sendOff() async -> Bool {
    let app = await dependencies.accessibility.frontmostApp()?.bundleID
    guard let chord = SendWish.chord(in: app) else { return false }
    let keys = InputAction.key(chord: chord, count: 1)
    return (try? await dependencies.actuator.perform(keys, speed: .fast)) != nil
  }

  private func write(_ text: String, isSent: Bool) async -> Bool {
    guard !text.isEmpty else { return true }
    guard await !dependencies.accessibility.isSecureInputActive() else {
      return keep(text, "I don't write while a password field is open.")
    }
    if let field = await dependencies.accessibility.focusedElement(), !field.isEditable,
      Self.withoutText.contains(field.role)
    {
      return keep(text, "There's no text field to write in.")
    }
    do {
      var lines = text.split(separator: "\n", omittingEmptySubsequences: false)[...]
      while let line = lines.popFirst() {
        // The next sentence follows on the same line.
        let piece = lines.isEmpty && !isSent ? line + " " : line
        if !piece.isEmpty {
          _ = try await dependencies.actuator.perform(.type(String(piece)), speed: .fast)
        }
        // Return alone sends the message in most chats.
        if !lines.isEmpty {
          _ = try await dependencies.actuator.perform(
            .key(chord: "shift+Return", count: 1), speed: .fast)
        }
      }
      return true
    } catch {
      // Stopped by the user. The box has the text.
      if Task.isCancelled { return false }
      return keep(text, "I couldn't write that here.")
    }
  }

  /// Nobody says a long text twice.
  private func keep(_ text: String, _ reason: String) -> Bool {
    copy(text)
    state.problem = reason + " Your text is copied: click where it belongs and press **⌘V**."
    return false
  }

  /// Where letters are commands or go nowhere. Everything unknown is written to: many apps don't tell what they have.
  private static let withoutText: Set<String> = [
    "Button", "List", "Outline", "Browser", "Image", "Slider", "CheckBox", "RadioButton",
    "PopUpButton", "Link",
  ]

  /// "Hey Kaido, dictate the following" isn't part of what follows, also when the box was open already.
  private func withoutOrder(_ text: String, _ update: TranscriptUpdate) -> String {
    guard openingUtterance == update.utterance || dictation.isEmpty,
      let opening = Dictation.opening(text)
    else { return openingUtterance == update.utterance && !update.isFinal ? "" : text }
    if update.isFinal {
      if opening.isPolished { isPolished = true }
      if let place = opening.place, state.dictationPlace == nil { prepare(place) }
    }
    return opening.words
  }

  /// At once, without waiting for anything. What was said by then is copied.
  func endDictation() {
    dictationEnd?.cancel()
    dictationEnd = nil
    placing?.cancel()
    placing = nil
    if let id = placingTask { Task { [agent] in await agent.stop(id, cause: .replaced) } }
    placingTask = nil
    guard state.isDictating else { return }
    state.isDictating = false
    (state.dictationPlace, state.isPlaceReady, state.leavesOthersOut) = (nil, false, false)
    (openingUtterance, isPolished, state.isPolishing) = (nil, false, false)
    state.transcript = nil
    state.dictated = ""
    dependencies.session.setDictating(false)
    expect { $0.isDictating = false }
    if !dictation.isEmpty {
      copy(dictation.text)
      state.problem = "Stopped. What you dictated is copied: press **⌘V** where you want it."
    }
    dictation = Dictation()
    let waiting = waitingForDictation
    waitingForDictation = []
    guard canWork, !waiting.isEmpty else { return }
    Task { [agent] in for id in waiting { await agent.resume(id) } }
  }

  func dictate(_ update: TranscriptUpdate) {
    if update.leavesOut { state.leavesOthersOut = true }
    if openingUtterance == update.utterance {
      if let opening = Dictation.opening(update.text) {
        misreadings = 0
        isPolished = isPolished || opening.isPolished
        // Halfway through, "into my" isn't the place yet.
        if let place = opening.place, state.dictationPlace == nil,
          update.isFinal || update.isLikelyOver || Dictation.isAnnounced(update.text)
        {
          prepare(place)
        }
      } else if !update.isFinal, dictation.isEmpty {
        // It only sounded like "dictate" for a moment, or it was "dictate a message to Anna". The box goes, and the sentence is heard like any other.
        misreadings += 1
        if misreadings > 1 { endDictation() }
        return
      }
    }
    // A shortcut may have ended it already. Those last words still belong to it.
    guard update.isFinal else {
      var preview = dictation
      _ = preview.hear(withoutOrder(state.liveText, update), isCommon: isCommon)
      state.dictated = preview.ending()
      return
    }
    (state.said, state.heard) = (nil, nil)
    let words = withoutOrder(update.text, update)
    if openingUtterance == update.utterance {
      openingUtterance = nil
      // "… and start dictating a message to Anna": it was more than that after all.
      if Dictation.opening(update.text) == nil, dictation.isEmpty {
        endDictation()
        return submit(update.text)
      }
    }
    askForNames(update.byEar, in: words)
    let step = dictation.hear(words, isCommon: isCommon)
    state.dictated = dictation.ending()
    guard dictationEnd == nil else { return }
    switch step {
    case .goOn: break
    case .cancel:
      dictation = Dictation()
      endDictation()
      play(.stop)
      if wasHiddenBeforeDictation { minimize() }
    case .end(let next):
      dictationEnd = Task { [weak self] in
        guard let self else { return }
        await self.writeDictation(
          hiding: self.wasHiddenBeforeDictation && (next.isEmpty || SendWish.isMeant(by: next)),
          then: next)
      }
    }
  }
}
