import Foundation
import Synchronization

/// What becomes of each sentence between the microphone and the first action: for finding out where words or time get lost.
///
/// Off until somebody switches it on in developer mode. It lives in memory only, never in a log or a file, because it holds what
/// was said, and it's gone when it's switched off or the app ends.
public final class HearingTrace: Sendable {
  public static let shared = HearingTrace()

  /// Why something was left out.
  public enum Cause: String, Sendable, Hashable, CaseIterable {
    case noVoice = "not a voice"
    case furtherAway = "further away"
    case quieterThanBefore = "quieter than the last sentence"
    case otherVoice = "another voice"
    case ownReply = "the app's own voice"
    case song = "a song"
    case notAddressed = "on a call, without the name"
  }

  public enum Step: Sendable, Hashable {
    /// The first sound loud enough to be a voice.
    case onset
    /// From here on the sound is kept.
    case kept
    /// It is a voice.
    case confirmed
    /// What it reads as so far.
    case words(String)
    /// This much sound was silenced for the reading before. Counts anew with each reading.
    case silenced(Cause, seconds: Double)
    /// Sound or words that are gone for good.
    case lost(Cause, seconds: Double, words: String)
    /// The pause after which the sentence counted as over.
    case over(pause: Double, why: String)
    case final(String)
    case request
    case tool(String)
    case action(String)
  }

  public struct Note: Sendable, Hashable {
    public var step: Step
    public var at: MonotonicTime
  }

  public struct Sentence: Sendable, Hashable, Identifiable {
    public var id: Int
    public var date: Date
    public var notes: [Note]
  }

  private struct State {
    var isOn = false
    var sentences: [Sentence] = []
    var count = 0
  }
  private static let most = 60
  private let state = Mutex(State())
  private let changes = Broadcaster<Void>()

  public init() {}

  public var isOn: Bool {
    get { state.withLock { $0.isOn } }
    set {
      state.withLock { state in
        state.isOn = newValue
        if !newValue { state.sentences = [] }
      }
      changes.send(())
    }
  }

  public var sentences: [Sentence] { state.withLock { $0.sentences } }
  /// Says when there's something new.
  public func news() -> AsyncStream<Void> { changes.subscribe() }
  public func clear() {
    state.withLock { $0.sentences = [] }
    changes.send(())
  }

  /// Costs nothing while it's off.
  public func note(_ step: @autoclosure () -> Step, at time: MonotonicTime = .now()) {
    let isNew = state.withLock { state in
      guard state.isOn else { return false }
      let step = step()
      if case .onset = step {
        state.count += 1
        state.sentences.append(
          Sentence(id: state.count, date: Date(), notes: [Note(step: step, at: time)]))
        if state.sentences.count > Self.most { state.sentences.removeFirst() }
        return true
      }
      guard let last = state.sentences.indices.last else { return false }
      // Only the first request, call and action of a sentence. Typed ones have no sentence.
      if state.sentences[last].notes.contains(where: { $0.step.isSameOnce(as: step) }) {
        return false
      }
      // Sound that's silenced over and over is one thing, with the newest number.
      if case .silenced(let cause, _) = step,
        let old = state.sentences[last].notes.firstIndex(where: {
          if case .silenced(cause, _) = $0.step { true } else { false }
        })
      {
        state.sentences[last].notes[old].step = step
        return true
      }
      state.sentences[last].notes.append(Note(step: step, at: time))
      return true
    }
    if isNew { changes.send(()) }
  }
}

extension HearingTrace.Step {
  fileprivate func isSameOnce(as other: Self) -> Bool {
    switch (self, other) {
    case (.request, .request), (.tool, .tool), (.action, .action), (.kept, .kept),
      (.confirmed, .confirmed):
      true
    default: false
    }
  }
}

extension HearingTrace.Sentence {
  /// Everything about one sentence in one line. Seconds count from the first sound, and after the sentence from its last word.
  public var line: String {
    guard let onset = notes.first?.at else { return "" }
    func since(_ time: MonotonicTime, _ start: MonotonicTime) -> String {
      String(format: "%.2f", locale: nil, (time - start).seconds)
    }
    var parts: [String] = []
    var readings = 0
    var text = ""
    var last: MonotonicTime?
    for note in notes {
      switch note.step {
      case .onset: break
      case .kept: parts.append("kept from \(since(note.at, onset))")
      case .confirmed: parts.append("a voice after \(since(note.at, onset))")
      case .words(let words): (readings, text) = (readings + 1, words)
      case .silenced(let cause, let seconds):
        if seconds >= 0.05 {
          parts.append(
            "silenced \(String(format: "%.1f", locale: nil, seconds)) s, \(cause.rawValue)")
        }
      case .lost(let cause, let seconds, let words):
        parts.append(
          "LOST \(words.isEmpty ? String(format: "%.1f s", locale: nil, seconds) : "“\(words)”"), \(cause.rawValue)"
        )
      case .over(let pause, let why):
        last = note.at + .seconds(-pause)
        parts.append("\(readings) readings")
        parts.append(
          "over after \(String(format: "%.2f", locale: nil, pause)) s of silence, \(why)")
      case .final(let words): text = words
      case .request: parts.append("request \(since(note.at, last ?? onset))")
      case .tool(let name): parts.append("\(name) \(since(note.at, last ?? onset))")
      case .action(let name): parts.append("done: \(name) \(since(note.at, last ?? onset))")
      }
    }
    return "“\(text)”  " + parts.joined(separator: ", ")
  }

  /// Each reading with its time, for a closer look.
  public var readings: [String] {
    guard let onset = notes.first?.at else { return [] }
    return notes.compactMap { note in
      guard case .words(let words) = note.step else { return nil }
      return String(format: "%6.2f  ", locale: nil, (note.at - onset).seconds) + words
    }
  }
}
