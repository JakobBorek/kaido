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

  /// The end of the last sound that's much quieter than the near voice. It only counts once it has turned out to be a voice, or
  /// typing would keep the sentence open.
  private var soft: MonotonicTime?

  /// `near` is how loud the user is, in decibels. `minimum` is how loud it has to be to begin.
  mutating func feed(
    _ chunk: AudioChunk, speech: Bool? = nil, near: Float? = nil, minimum: Float = 0
  ) {
    let level = chunk.rms
    let active = speech ?? (level > max(0.003, minimum, floor * (started == nil ? 3.5 : 2)))
    if active, started != nil, let near,
      NearVoice.level(ofPower: level * level) < near - NearVoice.margin
    {
      soft = chunk.end
      return
    }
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

  /// The quiet sound was somebody speaking softly.
  mutating func softWasVoice() {
    guard let soft, let last = lastVoice, soft > last else { return }
    lastVoice = soft
  }

  /// What came after that turned out to be somebody else, so the user has been silent since then.
  mutating func takeBack(to time: MonotonicTime) {
    soft = nil
    if let last = lastVoice, last > time { lastVoice = time }
  }

  /// What came before turned out to be nobody.
  mutating func moveStart(to time: MonotonicTime) {
    if let started { self.started = max(started, time) }
  }

  /// Ready for the next sentence, with the noise of the room as it is.
  mutating func rest() { (started, lastVoice, onset, soft) = (nil, nil, 0, nil) }

  /// Whether the user has said what they wanted to say. Text is recognized at once either way. This
  /// only decides when Wingsuit may start.
  func isComplete(
    at now: MonotonicTime, text: String, trailsOff: Bool = false, isDictating: Bool = false,
    turn: Float? = nil, isCommand: Bool = false
  ) -> Bool {
    guard started != nil, let lastVoice else { return false }
    let patience =
      isDictating
      ? Self.dictationPatience(after: text)
      : Self.patience(after: text, trailsOff: trailsOff, turn: turn, isCommand: isCommand)
    return now - lastVoice >= patience
  }

  /// Nothing happens at the end of a dictated sentence, so there's no hurry. The longer one stretch is, the better the
  /// recognizer knows where its sentences end. Only "Kaido, stop dictating" counts at once.
  static func dictationPatience(after text: String) -> Duration {
    Dictation.isEnding(text)
      ? .milliseconds(Dictation.isSending(text) ? 250 : 450) : .milliseconds(2000)
  }

  /// Why the wait is as long as it is, for whoever wants to know why a sentence ended.
  static func reason(for text: String, isDictating: Bool = false) -> String {
    if isDictating { return "dictation" }
    let count = words(in: text).count
    let patience = patience(after: text)
    return switch patience {
    case .milliseconds(250), .milliseconds(300), .milliseconds(350): "said at once"
    case .milliseconds(650): "a question"
    case .milliseconds(850): "a full stop"
    case .milliseconds(700): "short and finished"
    case .milliseconds(2500): "the last word calls for more"
    case .milliseconds(2000): "a skill is explained"
    default: count < 3 ? "a word or two" : "no full stop"
    }
  }

  /// Below that the melody says that more is coming.
  static let unfinished: Float = 0.3
  /// Below that it can't tell.
  static let unsure: Float = 0.7

  /// What the words say and how the voice ended, together. `turn` is how sure the melody is that they're through; nil when nobody has listened
  /// to it. Clearly in the middle of a thought, a full stop means nothing. It never makes the wait shorter.
  ///
  /// `isCommand`: it's all there is to a quick command that does no harm, such as "open Safari" or "next song". Nobody waits for more, and if
  /// more comes after all, it's heard as part of the same instruction.
  static func patience(
    after text: String, trailsOff: Bool = false, turn: Float?, isCommand: Bool = false
  ) -> Duration {
    let words = patience(after: text, trailsOff: trailsOff)
    guard words > .milliseconds(350) else { return words }
    if isCommand, (turn ?? 1) >= unfinished { return .milliseconds(300) }
    guard let turn else { return words }
    // The recognizer hears a question by its words. Nobody pauses to think behind the question mark.
    if text.hasSuffix("?"), words <= .milliseconds(1200) {
      return turn < unsure ? .milliseconds(1200) : words
    }
    if turn < unfinished { return max(words, .milliseconds(2000)) }
    return turn < unsure ? max(words, .milliseconds(1500)) : words
  }

  /// How long to wait for more. People stop to think in the middle of a sentence, and being cut off is
  /// worse than waiting a second: the first version waited 0.2 s, and its user complained at once.
  static func patience(after text: String, trailsOff: Bool = false) -> Duration {
    let words = words(in: text).map { $0.lowercased() }
    if !words.isEmpty, words.allSatisfy(emergencies.contains) { return .milliseconds(350) }
    // There's nothing to add to "quit Kaido".
    if QuitWish.isMeant(by: text) { return .milliseconds(300) }
    if MuteWish.isMeant(by: text) { return .milliseconds(300) }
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
  static let thinkingPause = Duration.milliseconds(200)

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
