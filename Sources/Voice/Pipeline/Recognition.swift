import Foundation
import WingsuitCore

typealias SpeechOutput = AsyncThrowingStream<SpeechEvent, any Error>.Continuation

func recognitionStream(
  _ run: @escaping @Sendable (SpeechOutput) async throws -> Void
) -> AsyncThrowingStream<SpeechEvent, any Error> {
  AsyncThrowingStream { output in
    let task = Task {
      do {
        try await run(output)
        output.finish()
      } catch {
        output.finish(
          throwing: error as? VoiceError ?? .engineFailed("Speech recognition stopped."))
      }
    }
    output.onTermination = { _ in task.cancel() }
  }
}

extension AudioChunk {
  var rms: Float {
    guard !samples.isEmpty else { return 0 }
    let power = samples.reduce(Float.zero) { $0 + $1 * $1 }
    return power.isFinite ? sqrt(power / Float(samples.count)) : 0
  }

  var end: MonotonicTime { startedAt + duration }

  func frames(of size: Int) -> [AudioChunk] {
    guard samples.count > size else { return [self] }
    return stride(from: 0, to: samples.count, by: size).map { offset in
      AudioChunk(
        samples: Array(samples[offset..<min(offset + size, samples.count)]),
        startedAt: startedAt + .seconds(Double(offset) / Self.sampleRate))
    }
  }
}

/// Track the last voiced sample independently of when a decoder publishes its text.
/// Allow a much longer thinking pause after an unfinished phrase.
struct Endpoint {
  private var floor: Float = 0.0007
  private var onset = 0
  private(set) var started: MonotonicTime?
  private(set) var lastVoice: MonotonicTime?

  /// `minimum` is how loud it has to be to count, when others are talking further away.
  mutating func feed(_ chunk: AudioChunk, speech: Bool? = nil, minimum: Float = 0) {
    let level = chunk.rms
    let active = speech ?? (level > max(0.003, minimum, floor * (started == nil ? 3.5 : 2)))
    if active {
      onset += chunk.samples.count
      if started == nil, onset >= 320 {
        started = chunk.end + .seconds(-Double(onset) / AudioChunk.sampleRate)
      }
      lastVoice = chunk.end
    } else {
      floor += (min(level, 0.02) - floor) * 0.06
      onset = 0
    }
  }

  /// Ready for the next sentence, with the noise of the room as it is.
  mutating func rest() { (started, lastVoice, onset) = (nil, nil, 0) }

  /// Whether the user has said what they wanted to say. Text is recognized at once either way. This
  /// only decides when Wingsuit may start.
  func isComplete(
    at now: MonotonicTime, text: String, trailsOff: Bool = false, isDictating: Bool = false
  ) -> Bool {
    guard started != nil, let lastVoice else { return false }
    let patience =
      isDictating
      ? Self.dictationPatience(after: text) : Self.patience(after: text, trailsOff: trailsOff)
    return now - lastVoice >= patience
  }

  /// Nothing happens at the end of a dictated sentence, so there's no hurry. The longer one stretch is, the better the
  /// recognizer knows where its sentences end. Only "Kaido, stop dictating" counts at once.
  static func dictationPatience(after text: String) -> Duration {
    Dictation.isEnding(text)
      ? .milliseconds(Dictation.isSending(text) ? 250 : 450) : .milliseconds(2000)
  }

  /// How long to wait for more. People stop to think in the middle of a sentence, and being cut off is
  /// worse than waiting a second: the first version waited 0.2 s, and its user complained at once.
  static func patience(after text: String, trailsOff: Bool = false) -> Duration {
    let words = words(in: text).map { $0.lowercased() }
    if !words.isEmpty, words.allSatisfy(emergencies.contains) { return .milliseconds(350) }
    // There's nothing to add to "quit Kaido".
    if QuitWish.isMeant(by: text) { return .milliseconds(300) }
    // Nor to "click send".
    if Dictation.isSending(text) { return .milliseconds(250) }
    if trailsOff || Self.trailsOff(text) { return .milliseconds(2500) }
    // Whoever explains a skill thinks between the sentences.
    if SkillRequest.mayBegin(text) { return .milliseconds(2000) }
    // The recognizer hears from the melody whether a sentence is over. Somebody who goes on after all is
    // still heard: it's added to the same task.
    if words.count >= 3 {
      if text.hasSuffix("?") { return .milliseconds(650) }
      if text.hasSuffix(".") || text.hasSuffix("!") { return .milliseconds(850) }
    }
    // "Click send." is all there is to it. "Okay." usually isn't.
    if words.count < 3, isSentence(text), !words.allSatisfy(hesitations.contains) {
      return .milliseconds(700)
    }
    return .milliseconds(words.count < 3 ? 1500 : 1200)
  }

  private static func isSentence(_ text: String) -> Bool {
    text.last.map { ".!?".contains($0) } ?? false
  }

  /// Said while thinking about what to say.
  private static let hesitations = Set([
    "okay", "ok", "so", "well", "um", "uh", "hey", "hi", "hello", "yeah", "yes", "alright", "right",
    "now", "and", "please", "gut", "also", "ja", "hallo", "na", "bitte", "wait",
  ])
  .union(AppIdentity.spokenNames)

  /// How long a pause has to be before the model may start thinking about a sentence.
  static let thinkingPause = Duration.milliseconds(300)

  /// Whether the pause comes after a whole sentence, so it's worth thinking ahead.
  static func isLikelyOver(_ text: String) -> Bool {
    isSentence(text) && !trailsOff(text) && words(in: text).count >= 3
  }

  /// Whoever says this wants it now.
  private static let emergencies = Set([
    "stop", "cancel", "halt", "stopp", "abbrechen", "approve", "genehmigen",
  ])
  .union(AppIdentity.spokenNames)

  static func words(in text: String) -> [Substring] {
    text.split { !$0.isLetter && !$0.isNumber }
  }

  /// Whether the last word calls for another one.
  static func trailsOff(_ text: String) -> Bool {
    words(in: text).last.map { openEnds.contains($0.lowercased()) } ?? false
  }

  private static let openEnds: Set<String> = [
    "and", "then", "or", "with", "for", "to", "a", "an", "the", "of", "into", "from", "but",
    "because", "if", "that", "my", "your", "about", "called", "named",
    "open", "find", "type", "write", "search", "please",
    "um", "uh", "er", "erm", "hmm", "like", "so",
    "und", "dann", "oder", "aber", "weil", "mit", "für", "den", "dem", "der", "die", "das", "ein",
    "eine", "einen", "mein", "meine", "bitte", "öffne", "suche", "schreib", "äh", "ähm",
    "e", "depois", "com", "para",
  ]
}
