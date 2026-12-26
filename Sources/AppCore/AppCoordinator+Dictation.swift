import AppKit
import ShellUI
import WingsuitCore

/// "Kaido, dictate the following", or ⌥D in any app. What the user says is collected in the box, however long they stop to
/// think, and written where their cursor is once they say "Kaido, stop dictating" or press ⌥D again. No task begins, no model
/// is asked, and nothing leaves the Mac.
extension AppCoordinator {
  func toggleDictation() {
    if state.isDictating { return finishDictation() }
    beginDictation()
  }

  func beginDictation(with words: String = "") {
    guard !state.isDictating else { return }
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
    if !words.isEmpty { _ = dictation.hear(words, isCommon: isCommon) }
    state.dictated = dictation.ending()
    state.isDictating = true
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

  /// The last words may still be on their way: whoever presses the shortcut has finished speaking.
  func finishDictation(hiding: Bool = false) {
    guard state.isDictating, dictationEnd == nil else { return }
    let hides = hiding || wasHiddenBeforeDictation
    dictationEnd = Task { [weak self, voice = dependencies.voice] in
      await voice.finishSentence()
      let deadline = MonotonicTime.now() + .milliseconds(1500)
      while let self, self.state.transcript != nil, .now() < deadline, !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(20))
      }
      guard let self, !Task.isCancelled else { return }
      await self.writeDictation(hiding: hides)
    }
  }

  /// Writes all of it and then does what was asked for in the same breath: "stop dictating and send it".
  private func writeDictation(hiding: Bool, then wish: String = "") async {
    let text = dictation.text
    var next = wish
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

  /// At once, without waiting for anything. What was said by then is copied.
  func endDictation() {
    dictationEnd?.cancel()
    dictationEnd = nil
    guard state.isDictating else { return }
    state.isDictating = false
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
    // A shortcut may have ended it already. Those last words still belong to it.
    guard update.isFinal else {
      var preview = dictation
      _ = preview.hear(state.liveText, isCommon: isCommon)
      state.dictated = preview.ending()
      return
    }
    (state.said, state.heard) = (nil, nil)
    let step = dictation.hear(update.text, isCommon: isCommon)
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
