@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import Speech
import Synchronization
import WingsuitCore

/// Only uses speech assets already installed by the OS. Dictation covers locales where
/// the larger progressive transcriber is unavailable. Neither path invokes an installer.
public actor SystemSpeechEngine: SpeechEngine {
  public nonisolated let info = SpeechEngineInfo(
    kind: .system, displayName: "System speech", downloadMegabytes: 0)
  private let locale: Locale
  private var warm: Analysis?
  private var selection: Selection?
  var usesDictation: Bool { selection?.dictation == true }
  private var generation = 0

  public init(locale: Locale = .current) { self.locale = locale }

  struct Selection: Sendable {
    let locale: Locale
    let dictation: Bool
  }

  private func installed() async -> Selection? {
    let modern = SpeechTranscriber.isAvailable ? await SpeechTranscriber.installedLocales : []
    let dictation = await DictationTranscriber.installedLocales
    for target in [locale, Locale(identifier: "en-US")] {
      for (locales, useDictation) in [(modern, false), (dictation, true)] {
        if let match = locales.first(where: { $0.identifier == target.identifier })
          ?? locales.first(where: { $0.language.languageCode == target.language.languageCode })
        {
          return Selection(locale: match, dictation: useDictation)
        }
      }
    }
    return nil
  }

  public var isInstalled: Bool { get async { await installed() != nil } }

  public func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
    if warm == nil {
      let ticket = generation
      guard let choice = await installed() else { throw VoiceError.modelNotInstalled }
      progress(0.2)
      let session = try await Analysis(choice)
      guard ticket == generation, !Task.isCancelled else {
        await session.cancel()
        throw CancellationError()
      }
      selection = choice
      warm = session
    }
    progress(1)
  }

  public func unload() async {
    generation += 1
    let previous = warm
    selection = nil
    warm = nil
    await previous?.cancel()
    await SpeechModels.endRetention()
  }

  fileprivate func next() async throws -> Analysis {
    if let warm {
      self.warm = nil
      return warm
    }
    guard let selection else { throw VoiceError.modelNotInstalled }
    return try await Analysis(selection)
  }

  public nonisolated func transcribe(
    _ audio: AsyncStream<AudioChunk>
  ) -> AsyncThrowingStream<SpeechEvent, any Error> {
    recognitionStream { output in
      var session = SystemSession(engine: self, output: output)
      do {
        for await chunk in audio {
          for frame in chunk.frames(of: 320) where !frame.samples.isEmpty {
            try Task.checkCancellation()
            try await session.accept(frame)
          }
        }
        try Task.checkCancellation()
        try await session.flush()
      } catch {
        await session.current?.cancel()
        throw error
      }
    }
  }
}

/// The system transcriber can be a whole model window behind. Make it finish during a pause, but keep
/// the utterance open. Finishing in the middle of a sentence changes words ("and" becomes "Anne"),
/// so that text is only final if the user has really stopped. If they go on, the audio is decoded
/// again as one piece. Capture keeps queuing frames meanwhile.
private struct SystemSession {
  /// Longer stretches aren't decoded again, or every pause in a dictation would take longer.
  private static let longestRepeat = Duration.seconds(12)

  let engine: SystemSpeechEngine
  let output: SpeechOutput
  private var endpoint = Endpoint()
  private var lead: [AudioChunk] = []
  /// Everything since the last settled word.
  private var heard: [AudioChunk] = []
  private(set) var current: Analysis?
  private var number = 0
  private var words = SystemWords()

  init(engine: SystemSpeechEngine, output: SpeechOutput) {
    self.engine = engine
    self.output = output
  }

  mutating func accept(_ frame: AudioChunk) async throws {
    let starting = endpoint.started == nil
    let lastVoice = endpoint.lastVoice
    endpoint.feed(frame)
    guard let start = endpoint.started else {
      lead.append(frame)
      if lead.count > 12 { lead.removeFirst() }
      return
    }
    if starting {
      number += 1
      output.yield(.speechStarted(at: start))
      heard = lead
      lead.removeAll(keepingCapacity: true)
    }
    let goesOn = endpoint.lastVoice == frame.end
    if current == nil, goesOn, let lastVoice { heard = heard.shorteningPause(after: lastVoice) }
    heard.append(frame)
    if let current {
      try await current.write(frame)
    } else if goesOn {
      let analysis = try await engine.next()
      current = analysis
      try await analysis.start(number, output, after: words.stable)
      for buffer in heard { try await analysis.write(buffer) }
    }
    guard let last = endpoint.lastVoice, frame.end - last >= .milliseconds(100) else { return }
    try await drain()
    if endpoint.isComplete(at: frame.end, text: words.text, trailsOff: words.trailsOff) {
      try await flush()
    }
  }

  private mutating func drain() async throws {
    guard let current else { return }
    var settledEnd: Duration
    (words, settledEnd) = try await current.finish()
    self.current = nil
    let length = heard.reduce(Duration.zero) { $0 + $1.duration }
    if length > Self.longestRepeat, !words.trailsOff {
      words.settle()
      settledEnd = length
    }
    var end = Duration.zero
    heard = Array(
      heard.drop { frame in
        end += frame.duration
        return end <= settledEnd
      })
  }

  mutating func flush() async throws {
    guard endpoint.started != nil, let end = endpoint.lastVoice else { return }
    try await drain()
    try Task.checkCancellation()
    output.yield(.speechEnded(at: end))
    output.yield(
      .transcript(
        .init(utterance: number, stableText: words.text, isFinal: true, speechEndedAt: end)))
    endpoint = Endpoint()
    words = SystemWords()
    heard.removeAll()
  }
}

extension [AudioChunk] {
  /// Leaves 80 ms where someone stopped to think. Measured: from 140 ms on, the system hears two
  /// sentences and bends the words around the gap to fit.
  func shorteningPause(after time: MonotonicTime) -> [AudioChunk] {
    let pause = drop { $0.startedAt < time }
    // A soft consonant can hide at either end.
    guard pause.count > 4 else { return self }
    return Array(prefix(count - pause.count) + pause.prefix(1) + pause.suffix(3))
  }
}

/// The words of one utterance. Only what was confirmed while the user went on talking is stable.
struct SystemWords: Sendable {
  private(set) var stable = ""
  /// Confirmed only because the audio stopped, so more audio could still change it.
  private(set) var ending = ""
  private(set) var draft = ""
  /// The last word calls for another one.
  private(set) var trailsOff = false
  private(set) var isEnding = false

  var changeable: String { Self.join(ending, draft) }
  var text: String { Self.join(stable, changeable) }

  init(after stable: String = "") { self.stable = stable }

  mutating func receive(_ value: String, confirmed: Bool) {
    let words = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard confirmed else {
      draft = words
      return
    }
    if isEnding {
      // The end of the audio turns an open word into a closing one. The guess before it knew better,
      // unless it was simply shorter.
      trailsOff =
        Endpoint.trailsOff(words) || Self.soundsOpen(words)
        || (Endpoint.words(in: draft).count == Endpoint.words(in: words).count
          && Endpoint.trailsOff(draft))
      ending = Self.join(ending, words)
    } else {
      stable = Self.join(stable, words)
    }
    draft = ""
  }

  /// At the end of the audio, "Send the report to" is written with "too".
  private static func soundsOpen(_ text: String) -> Bool {
    Endpoint.words(in: text).last?.lowercased() == "too"
  }

  /// The audio stops here, at least for now.
  mutating func end() { isEnding = true }

  mutating func settle() { self = SystemWords(after: text) }

  private static func join(_ a: String, _ b: String) -> String {
    [a, b].filter { !$0.isEmpty }.joined(separator: " ")
  }
}

private actor Analysis {
  let analyzer: SpeechAnalyzer
  let module: any SpeechModule
  let converter: PCMConverter
  let source: AVAudioFormat
  let input = AsyncStream<AnalyzerInput>.makeStream()
  private var reader: Task<Void, any Error>?
  private var words = SystemWords()
  /// Where the last stable word ends, counted from the first sample.
  private var stableEnd = Duration.zero

  init(_ selection: SystemSpeechEngine.Selection) async throws {
    if selection.dictation {
      module = DictationTranscriber(locale: selection.locale, preset: .progressiveShortDictation)
    } else {
      module = SpeechTranscriber(
        locale: selection.locale, transcriptionOptions: [],
        reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }
    source = try PCMConverter.mono()
    guard
      let format = await SpeechAnalyzer.bestAvailableAudioFormat(
        compatibleWith: [module], considering: source)
    else { throw VoiceError.modelNotInstalled }
    converter = try PCMConverter(from: source, to: format)
    analyzer = SpeechAnalyzer(
      modules: [module],
      options: .init(priority: .userInitiated, modelRetention: .lingering))
    try await analyzer.prepareToAnalyze(in: format)
  }

  func start(_ number: Int, _ output: SpeechOutput, after stable: String) async throws {
    words = SystemWords(after: stable)
    reader = Task { [module] in
      if let transcriber = module as? SpeechTranscriber {
        for try await result in transcriber.results {
          partial(result.text, result.isFinal, result.range, number, output)
        }
      } else if let transcriber = module as? DictationTranscriber {
        for try await result in transcriber.results {
          partial(result.text, result.isFinal, result.range, number, output)
        }
      }
    }
    try await analyzer.start(inputSequence: input.stream)
  }

  private func partial(
    _ result: AttributedString, _ confirmed: Bool, _ range: CMTimeRange, _ number: Int,
    _ output: SpeechOutput
  ) {
    guard !Task.isCancelled else { return }
    words.receive(String(result.characters), confirmed: confirmed)
    if confirmed, !words.isEnding, range.end.isNumeric { stableEnd = .seconds(range.end.seconds) }
    if !words.text.isEmpty {
      output.yield(
        .transcript(
          .init(
            utterance: number, stableText: words.stable,
            volatileText: words.changeable)))
    }
  }

  func write(_ chunk: AudioChunk) throws {
    let count = UInt32(chunk.samples.count)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: count),
      let channel = buffer.floatChannelData?[0]
    else { throw VoiceError.noInputDevice }
    buffer.frameLength = count
    channel.update(from: chunk.samples, count: Int(count))
    let pcm = try converter.convert(buffer)
    if pcm.frameLength > 0 { input.continuation.yield(AnalyzerInput(buffer: pcm)) }
  }

  func finish() async throws -> (SystemWords, stableEnd: Duration) {
    words.end()
    input.continuation.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    try await reader?.value
    try Task.checkCancellation()
    return (words, stableEnd)
  }

  func cancel() async {
    reader?.cancel()
    input.continuation.finish()
    await analyzer.cancelAndFinishNow()
  }
}
