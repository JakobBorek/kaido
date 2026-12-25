@preconcurrency import CoreML
import FluidAudio
import Foundation
import Synchronization
import WingsuitCore

/// Calling prepare directly from setup opts in to installing the pinned speech files.
/// Ordinary listening uses prepareInstalled, which never makes a network request.
/// Quick enough to look at the beginning of every sentence.
protocol WordReading: Sendable {
  func words(in samples: [Float]) async -> String?
}

public actor ParakeetEngine: SpeechEngine, WordReading {
  public nonisolated let info = SpeechEngineInfo(
    kind: .parakeet, displayName: "Parakeet", downloadMegabytes: 635)
  private let assets: SpeechAssets
  private var models: Recognizers?
  private var loading: Task<Recognizers, any Error>?
  private var generation = 0
  private nonisolated let nearOnly = Mutex(true)
  /// Listens only to the voice closest to the microphone. Counts from the next start of listening.
  public nonisolated var hearsOnlyNearVoice: Bool {
    get { nearOnly.withLock { $0 } }
    set { nearOnly.withLock { $0 = newValue } }
  }

  private nonisolated let owner = Mutex<(OwnVoice, [Float])?>(nil)
  /// Listens only to this voice. Counts from the next start of listening.
  public nonisolated var ownVoice: (OwnVoice, [Float])? {
    get { owner.withLock { $0 } }
    set { owner.withLock { $0 = newValue } }
  }

  private nonisolated let noise = Mutex<@Sendable () -> Bool>({ false })
  /// Whether the Mac plays something in the room. Then loudness says nothing about who is speaking: a line of a song that
  /// slipped through once made the user "somebody further away" for a whole minute.
  public nonisolated func listenThroughMusic(when isPlaying: @escaping @Sendable () -> Bool) {
    noise.withLock { $0 = isPlaying }
  }

  private nonisolated let dictating = Mutex(false)
  /// A text is being dictated: pauses are for thinking.
  nonisolated func setDictating(_ isDictating: Bool) { dictating.withLock { $0 = isDictating } }

  private nonisolated let isFinishing = Mutex(false)
  /// Ends the sentence that's being spoken with the next bit of sound.
  nonisolated func finishSentence() { isFinishing.withLock { $0 = true } }
  fileprivate nonisolated func takeFinishing() -> Bool {
    isFinishing.withLock { isFinishing in
      defer { isFinishing = false }
      return isFinishing
    }
  }

  public init(folder: URL = AppPaths.models.appending(path: "parakeet-v3")) {
    assets = SpeechAssets(folder: folder)
  }

  public var isInstalled: Bool {
    get async { models != nil || (try? assets.installed()) == true }
  }

  public func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
    try await load(install: true, progress: progress)
  }

  func prepareInstalled() async throws {
    try await load(install: false) { _ in }
  }

  private func load(install: Bool, progress: @escaping @Sendable (Double) -> Void) async throws {
    if models != nil { return progress(1) }
    let ticket = generation
    if let loading {
      let local = try await loading.value
      try Task.checkCancellation()
      guard ticket == generation else { throw CancellationError() }
      models = local
      return progress(1)
    }
    let job = Task { [assets] in
      if install {
        try await assets.install { fraction in progress(fraction * 0.8) }
      } else if try !assets.installed() {
        throw VoiceError.modelNotInstalled
      }
      try Task.checkCancellation()
      let local = try Recognizers(folder: assets.folder)
      progress(0.9)
      _ = try await local.decode([Float](repeating: 0, count: 8000))
      _ = try await local.vad.processStreamingChunk(
        [Float](repeating: 0, count: VadManager.chunkSize),
        state: .initial())
      try Task.checkCancellation()
      return local
    }
    loading = job
    defer { if generation == ticket { loading = nil } }
    let local = try await withTaskCancellationHandler {
      try await job.value
    } onCancel: {
      job.cancel()
    }
    guard generation == ticket else { throw CancellationError() }
    models = local
    progress(1)
  }

  public func unload() async {
    generation += 1
    loading?.cancel()
    loading = nil
    let local = models
    models = nil
    await local?.manager.cleanup()
  }

  /// The words in a short piece of sound, without a session. Nil when the recognizer isn't there.
  func words(in samples: [Float]) async -> String? {
    guard let models, !samples.isEmpty else { return nil }
    return try? await models.decode(samples).text
  }

  public nonisolated func transcribe(
    _ audio: AsyncStream<AudioChunk>
  ) -> AsyncThrowingStream<SpeechEvent, any Error> {
    recognitionStream { output in
      guard let models = await self.models else { throw VoiceError.modelNotInstalled }
      var session = ParakeetSession(
        models: models, output: output, nearOnly: self.hearsOnlyNearVoice, owner: self.ownVoice,
        isNoisy: self.noise.withLock { $0 })
      for await input in audio {
        for frame in input.frames(of: 320) where !frame.samples.isEmpty {
          try Task.checkCancellation()
          try await session.accept(frame, isDictating: self.dictating.withLock { $0 })
          if self.takeFinishing() { try await session.flush() }
        }
      }
      try Task.checkCancellation()
      try await session.flush()
    }
  }
}

private struct Recognizers: Sendable {
  let manager: AsrManager
  let vad: VadManager

  init(folder: URL) throws {
    // The local-only loader never contacts a model registry or repairs files online.
    // loadLocal would also load this optional, unpinned component if present.
    guard !FileManager.default.fileExists(atPath: folder.appending(path: "CtcHead.mlmodelc").path)
    else { throw VoiceError.engineFailed("Unexpected speech model component.") }
    let models = try AsrModels.loadLocal(
      from: folder, version: .v3, encoderPrecision: .int8V2,
      encoderComputeUnits: .cpuAndNeuralEngine)
    manager = AsrManager(models: models)
    let config = MLModelConfiguration()
    config.computeUnits = .cpuOnly
    let detector = try MLModel(
      contentsOf: folder.appending(path: SpeechAssets.vad),
      configuration: config)
    vad = VadManager(vadModel: detector)
  }

  func decode(_ samples: [Float]) async throws -> ASRResult {
    var state = try TdtDecoderState(decoderLayers: 2)
    var padded = samples
    if padded.count < 4800 { padded += Array(repeating: 0, count: 4800 - padded.count) }
    return try await manager.transcribe(padded, decoderState: &state)
  }
}

/// A word is committed only behind a complete word of right context, after three
/// agreeing decodes. Keep the rest editable. Re-decoding never rewrites a commitment.
/// Decoding a pause repeats the last answer without hearing anything new, so it's no evidence.
struct WordCommitment {
  private(set) var stable: [String] = []
  private var previous: [String] = []
  private var earlier: [String] = []
  private(set) var draft: [String] = []
  /// The newest reading of everything, without regard to what was committed.
  private var whole: [String] = []
  var text: String { (stable + draft).joined(separator: " ") }
  /// For the end of the utterance: with the whole sentence in its ear the recognizer reads names and small
  /// words better than it did halfway through.
  var final: String { whole.isEmpty ? text : whole.joined(separator: " ") }

  /// Carry all commitments across a window shift, even those that are still
  /// inside the acoustic overlap. Only fresh hypotheses need to earn agreement.
  mutating func removePrefix(_ count: Int) -> String {
    let prefix = stable.prefix(count).joined(separator: " ")
    stable.removeFirst(count)
    earlier = []
    previous = stable + draft
    whole = previous
    return prefix
  }

  mutating func update(_ text: String, isPause: Bool = false) {
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    if !words.isEmpty { whole = words }
    guard words.count >= stable.count else { return }
    if isPause {
      draft = Array(words.dropFirst(stable.count))
      return
    }
    let limit = min(words.count - 1, previous.count, earlier.count)
    if words.starts(with: stable) {
      while stable.count < limit, earlier[stable.count] == words[stable.count],
        previous[stable.count] == words[stable.count]
      {
        stable.append(words[stable.count])
      }
    }
    draft = Array(words.dropFirst(stable.count))
    earlier = previous
    previous = words
  }
}

private struct ParakeetSession {
  let models: Recognizers
  let output: SpeechOutput
  private var detector = VadStreamState.initial()
  private var pending: [Float] = []
  private var leading: [Float] = []
  private var audio: [Float] = []
  private var endpoint = Endpoint()
  private var confirmed = false
  private var id = 0
  private var words = WordCommitment()
  private var prefix = ""
  private var decoded = 0
  private var decodedEnd: MonotonicTime?
  /// The end of the last word before the pause that was reported as a likely end.
  private var announced: MonotonicTime?
  private let nearOnly: Bool
  private var hasReadEnding = false
  /// How loud the user is, once enough was said.
  private var near: Float?
  /// The same from the last sentence: somebody else may be the first to speak this time.
  private var usual: (level: Float, at: MonotonicTime)?

  private let owner: (OwnVoice, [Float])?
  private let judge: VoiceJudge?
  private let isNoisy: @Sendable () -> Bool
  /// How many samples of this sentence have been cut off at the front.
  private var trimmed = 0
  /// Whose stretches were left out of the last reading.
  private var leftOut: Set<VoiceJudge.Stretch> = []

  init(
    models: Recognizers, output: SpeechOutput, nearOnly: Bool, owner: (OwnVoice, [Float])? = nil,
    followsOther: Bool = false, isNoisy: @escaping @Sendable () -> Bool = { false }
  ) {
    self.isNoisy = isNoisy
    self.models = models
    self.output = output
    self.nearOnly = nearOnly
    self.owner = owner
    judge = owner.map {
      VoiceJudge(own: $0.0, profile: $0.1, followsOther: followsOther, isLenient: isNoisy())
    }
  }

  mutating func accept(_ frame: AudioChunk, isDictating: Bool = false) async throws {
    let wasSilent = endpoint.started == nil
    // Others who go on talking must not keep the sentence open.
    if let judge, !wasSilent, await judge.isOtherSpeaking {
      endpoint.feed(frame, speech: false)
    } else {
      endpoint.feed(frame, minimum: minimum(at: frame.end))
    }
    if wasSilent {
      leading += frame.samples
      if leading.count > 3840 { leading.removeFirst(leading.count - 3840) }
      guard endpoint.started != nil else { return }
      audio = leading
      leading.removeAll(keepingCapacity: true)
      pending = audio
    } else {
      audio += frame.samples
      pending += frame.samples
    }
    if pending.count >= VadManager.chunkSize {
      try await classify()
      if !confirmed, audio.count > 16000 {
        reset()
        return
      }
    }
    guard let last = endpoint.lastVoice else { return }
    let quiet = frame.end - last
    if confirmed, audio.count >= 4800, decodedEnd != last,
      audio.count - decoded >= 3200 || quiet >= .milliseconds(60)
    {
      try await decode(isPause: quiet >= .milliseconds(60))
    }
    // The "x" of "checkbox" is too quiet to count as the near voice, so it's read once more with it.
    if confirmed, near != nil, decodedEnd == last, !hasReadEnding,
      quiet >= .milliseconds(20 * NearVoice.after)
    {
      try await decode(isPause: true)
      hasReadEnding = true
    }
    if confirmed, quiet >= Endpoint.thinkingPause, announced != last,
      Endpoint.isLikelyOver(words.final)
    {
      announced = last
      var update = TranscriptUpdate(utterance: id, stableText: join(prefix, words.final))
      update.isLikelyOver = true
      output.yield(.transcript(update))
    }
    if endpoint.isComplete(at: frame.end, text: words.text, isDictating: isDictating) {
      try await flush()
    }
  }

  private mutating func classify() async throws {
    let count = min(pending.count, VadManager.chunkSize)
    guard count > 0 else { return }
    var window = Array(pending.prefix(count))
    pending.removeFirst(count)
    window += Array(repeating: 0, count: VadManager.chunkSize - count)
    let result = try await models.vad.processStreamingChunk(window, state: detector)
    detector = result.state
    if !confirmed, result.probability >= 0.45, let start = endpoint.started {
      confirmed = true
      id += 1
      output.yield(.speechStarted(at: start))
    }
  }

  private mutating func decode(isPause: Bool) async throws {
    guard let sound = await userVoice(isPause: isPause) else {
      words = WordCommitment()
      (decoded, decodedEnd, hasReadEnding) = (audio.count, endpoint.lastVoice, true)
      return
    }
    let result = try await models.decode(sound)
    try Task.checkCancellation()
    decoded = audio.count
    decodedEnd = endpoint.lastVoice
    hasReadEnding = false
    words.update(result.text, isPause: isPause)
    if !words.text.isEmpty {
      output.yield(
        .transcript(
          .init(
            utterance: id,
            stableText: join(prefix, words.stable.joined(separator: " ")),
            volatileText: words.draft.joined(separator: " "))))
    }
    // Roll the acoustic window only at an agreed word boundary, leaving context for
    // the still-changing tail. Long dictation stays one utterance.
    if audio.count > 192000, let times = result.tokenTimings {
      let timed = buildWordTimings(from: times)
      let n = min(words.stable.count, timed.prefix { $0.endTime < 9 }.count)
      if n > 0, n < timed.count, timed[n].startTime.isFinite, timed[n].startTime > 0,
        timed[n].startTime < 12
      {
        prefix = join(prefix, words.removePrefix(n))
        let cut = Int(timed[n].startTime * 16000)
        audio.removeFirst(cut)
        trimmed += cut
        decoded -= cut
      }
    }
  }

  /// The recording without the others. Nil when nobody near said anything.
  private mutating func nearVoice() -> [Float]? {
    let levels = NearVoice.levels(of: audio)
    guard let level = NearVoice.reference(levels) else { return audio }
    if let expected = expectedLevel, level < expected - NearVoice.change { return nil }
    if let near, level > near + NearVoice.margin {
      // What came before was somebody else. Nothing of it may stay.
      words = WordCommitment()
    }
    near = level
    return NearVoice.only(audio, levels, reference: level)
  }

  /// The recording with only the user in it, as far as that's known by now. Nil when they said nothing.
  private mutating func userVoice(isPause: Bool) async -> [Float]? {
    guard let sound = nearOnly && !isNoisy() ? nearVoice() : audio else { return nil }
    guard let judge else { return sound }
    let levels = NearVoice.levels(of: sound)
    let loud = (NearVoice.reference(levels) ?? -40) - NearVoice.margin
    let stretches = VoiceJudge.stretches(levels, above: loud, offset: trimmed, isOver: isPause)
    await judge.look(at: stretches, in: audio, offset: trimmed)
    let others = await judge.others(in: audio, offset: trimmed)
    if !others.subtracting(leftOut).isEmpty {
      // Words of somebody else may already count as certain. They go.
      words = WordCommitment()
    }
    leftOut = others
    return Self.without(others, sound, stretches, trimmed)
  }

  private static func without(
    _ others: Set<VoiceJudge.Stretch>, _ sound: [Float], _ all: [VoiceJudge.Stretch], _ offset: Int
  ) -> [Float]? {
    guard !others.isEmpty else { return sound }
    // Nothing of the user in it, and nothing that's still undecided.
    if !all.isEmpty, all.allSatisfy(others.contains) { return nil }
    var result = sound
    for stretch in others {
      let from = max(0, stretch.start - offset)
      let to = min(result.count, stretch.end - offset)
      if from < to { for index in from..<to { result[index] = 0 } }
    }
    return result
  }

  private var expectedLevel: Float? {
    guard nearOnly, !isNoisy(), let usual, let now = endpoint.lastVoice,
      now - usual.at < NearVoice.memory
    else {
      return nil
    }
    return usual.level
  }

  /// How loud a sound has to be to count, when others are talking further away.
  private func minimum(at time: MonotonicTime) -> Float {
    guard nearOnly, !isNoisy() else { return 0 }
    var level = near.map { $0 - NearVoice.margin }
    if level == nil, let usual, time - usual.at < NearVoice.memory {
      level = usual.level - NearVoice.change
    }
    return level.map { pow(10, $0 / 20) } ?? 0
  }

  mutating func flush() async throws {
    guard let last = endpoint.lastVoice, endpoint.started != nil else { return }
    if !confirmed { try await classify() }
    if confirmed {
      if decodedEnd != last { try await decode(isPause: true) }
      if let judge {
        // Mostly it has long been decided: the pause before this was longer.
        await judge.finish(within: .milliseconds(200))
        if await judge.others(in: audio, offset: trimmed) != leftOut {
          await judge.finish(within: .milliseconds(200))
          try await decode(isPause: true)
        }
      }
      output.yield(.speechEnded(at: last))
      output.yield(
        .transcript(
          .init(
            utterance: id, stableText: join(prefix, words.final),
            isFinal: true, speechEndedAt: last)))
    }
    let isOther = await judge?.isOtherSpeaking ?? false
    reset(followsOther: isOther)
  }

  private func join(_ a: String, _ b: String) -> String {
    [a, b].filter { !$0.isEmpty }.joined(separator: " ")
  }

  private mutating func reset(followsOther: Bool = false) {
    let previous = id
    var usual = usual
    if let near, let last = endpoint.lastVoice, !words.final.isEmpty { usual = (near, last) }
    self = ParakeetSession(
      models: models, output: output, nearOnly: nearOnly, owner: owner, followsOther: followsOther,
      isNoisy: isNoisy)
    id = previous
    self.usual = usual
  }
}
