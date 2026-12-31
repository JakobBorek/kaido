import Foundation
import Synchronization

/// Shared by the coordinator and engine. Lock and mute take effect synchronously, before
/// the async work of pausing tasks or stopping the microphone can finish.
package final class SessionAccess: Sendable {
  private struct State: Sendable {
    var suspended = false
    /// Setup isn't finished: the engine rests, but quick commands may be spoken.
    var isSettingUp = false
    var voiceSince: MonotonicTime? = .init(nanoseconds: 0)
    var managesVoice = false
    var demonstrating = false
    /// Everything that's said is written down in the app in front.
    var dictating = false
    /// A review is on screen. Whatever is said now is about it and never reaches the model.
    var reviewing = false
  }
  private let state = Mutex(State())

  package var suspended: Bool { state.withLock { $0.suspended } }

  package func setSuspended(_ suspended: Bool, isSettingUp: Bool = false) {
    state.withLock {
      $0.suspended = suspended
      $0.isSettingUp = suspended && isSettingUp
      if suspended, !isSettingUp { $0.voiceSince = nil }
    }
  }

  package func listen(_ enabled: Bool) {
    state.withLock {
      $0.managesVoice = true
      $0.voiceSince = enabled && (!$0.suspended || $0.isSettingUp) ? .now() : nil
    }
  }

  package func setReviewing(_ active: Bool) { state.withLock { $0.reviewing = active } }

  package func setDictating(_ active: Bool) { state.withLock { $0.dictating = active } }

  package func setDemonstrating(_ active: Bool) {
    state.withLock { $0.demonstrating = active }
  }

  package enum Destination: Equatable { case discard, coordinator, engine }

  package func route(_ update: TranscriptUpdate) -> Destination {
    let current = state.withLock { $0 }
    guard !current.suspended || current.isSettingUp, let start = current.voiceSince,
      update.at >= start
    else { return .discard }
    if current.isSettingUp || current.reviewing || current.dictating { return .coordinator }
    guard current.managesVoice else { return .engine }
    // Before the engine makes a task of "I want to dictate the following".
    if !current.demonstrating, Dictation.opening(update.text) != nil { return .coordinator }
    let text = Self.command(update.text)
    if current.demonstrating || Self.demonstration(text) != nil
      || (!update.isFinal && Self.showing.contains { $0.hasPrefix(text) })
    {
      return .coordinator
    }
    return .engine
  }

  package static func command(_ text: String) -> String {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
      .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
  }

  /// "Watch me do this", "learn from me how to …", "let me show you …": the user wants to show something. Returns
  /// what it's about, which may be nothing yet, or nil when it's something else.
  package static func demonstration(_ text: String) -> String? {
    guard SkillRequest(text) == nil else { return nil }
    let command = command(text)
    guard
      let phrase = showing.first(where: { phrase in
        guard command.hasPrefix(phrase) else { return false }
        return command.dropFirst(phrase.count).first.map { !$0.isLetter && $0 != "'" } ?? true
      })
    else { return nil }
    var about = Substring(command.dropFirst(phrase.count))
    let edges = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
    var isShorter = true
    while isShorter {
      about = Substring(about.trimmingCharacters(in: edges))
      isShorter = false
      for filler in [
        "how to", "how i", "how you", "how", "to", "and", "wie man", "wie ich", "wie", "das",
        "this",
      ]
      where about == filler || about.hasPrefix(filler + " ") {
        about = about.dropFirst(filler.count)
        isShorter = true
        break
      }
    }
    return ["it", "do", "do it", "do this", "mache", "mach", "es mache", "that"].contains(
      String(about)) ? "" : String(about)
  }

  /// Longer ones first: "watch me" is the start of the first.
  private static let showing = [
    "watch me do this", "watch how i do this", "watch how i", "watch what i do", "watch me",
    "learn this from me", "learn from me", "learn how i do this", "learn how i", "let me show you",
    "i'll show you", "i will show you", "i want to show you", "schau mir zu", "lerne von mir",
    "lern von mir",
    "ich zeig dir", "ich zeige dir", "ich zeig's dir",
  ]

  /// Ends a demonstration.
  package static func isEnd(_ text: String) -> Bool {
    let words = command(text)
    return [
      "done", "stop", "finished", "i'm done", "i am done", "ok done", "okay done", "that's it",
      "that was it",
      "that's all", "stop watching", "stop recording", "fertig", "ich bin fertig", "das war's",
      "das wars",
    ].contains(words)
  }
}
