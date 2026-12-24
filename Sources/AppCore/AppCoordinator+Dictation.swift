import Foundation
import ShellUI
import WingsuitCore

/// What a dictated sentence turns into.
enum DictationStep: Equatable {
  case write(String)
  case newLine(Int)
  case end

  init?(_ words: String) {
    let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    switch SessionAccess.command(text) {
    case "new line", "next line", "neue zeile", "nächste zeile": self = .newLine(1)
    case "new paragraph", "neuer absatz": self = .newLine(2)
    case "stop dictation", "stop dictating", "end dictation", "dictation off", "diktat beenden",
      "diktat stoppen", "diktat ende":
      self = .end
    // The next sentence follows on the same line.
    default: self = .write(MathNotation.dictated(text) + " ")
    }
  }
}

/// ⌥D in any app: what the user says is written where their cursor is. No task begins, no model is asked, and
/// nothing leaves the Mac.
extension AppCoordinator {
  func toggleDictation() {
    if state.isDictating { return finishDictation() }
    guard isSessionActive, ready, !budgetBlocksInput, state.reviews.isEmpty else {
      return play(.stop)
    }
    guard dependencies.permissions.status(of: .microphone) == .granted else {
      openBar()
      state.problem = "Allow microphone access in Settings to use dictation."
      return
    }
    guard !state.hasRunningTask else {
      state.problem = "\(AppIdentity.name) is working. Dictate when it's done, or stop it first."
      return play(.stop)
    }
    wasHiddenBeforeDictation = !state.isVisible
    state.isDictating = true
    state.reply = nil
    state.said = nil
    dependencies.session.setDictating(true)
    // "Click sent" is just a sentence now.
    expect { $0.buttons = [] }
    startTalking()
  }

  /// The last words may still be on their way: whoever presses the shortcut has finished speaking.
  func finishDictation() {
    guard state.isDictating, dictationEnd == nil else { return }
    dictationEnd = Task { [weak self, voice = dependencies.voice] in
      await voice.finishSentence()
      let deadline = MonotonicTime.now() + .milliseconds(1500)
      while let self, self.state.transcript != nil, .now() < deadline, !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(20))
      }
      guard let self, !Task.isCancelled else { return }
      await self.writing?.value
      let hides = self.wasHiddenBeforeDictation
      self.endDictation()
      if hides { self.minimize() }
    }
  }

  /// At once, without waiting for anything.
  func endDictation() {
    dictationEnd?.cancel()
    dictationEnd = nil
    guard state.isDictating else { return }
    state.isDictating = false
    state.transcript = nil
    dependencies.session.setDictating(false)
  }

  func dictate(_ update: TranscriptUpdate) {
    guard update.isFinal else { return }
    // It's in the app already. The box is for what's being said now.
    (state.said, state.heard) = (nil, nil)
    guard let step = DictationStep(update.text) else { return }
    if step == .end { return finishDictation() }
    let previous = writing
    writing = Task { [weak self, dependencies] in
      await previous?.value
      guard let self, self.state.isDictating else { return }
      do {
        switch step {
        case .write(let text):
          guard await !dependencies.accessibility.isSecureInputActive() else {
            self.state.problem = "That's a password field. Please type it yourself."
            return
          }
          _ = try await dependencies.actuator.perform(.type(text), speed: .fast)
        case .newLine(let count):
          // Return alone sends the message in most chats.
          _ = try await dependencies.actuator.perform(
            .key(chord: "shift+Return", count: count), speed: .fast)
        case .end: break
        }
      } catch {
        self.state.problem = "I couldn't write that. Click into a text field and say it again."
      }
    }
  }
}
