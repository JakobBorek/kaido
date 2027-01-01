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

  private nonisolated let owner = Mutex<(OwnVoice, [Float]?)?>(nil)
  /// Compares voices, and listens only to the one the user has taught it, if they have. Counts from the next start of listening.
  public nonisolated var ownVoice: (OwnVoice, [Float]?)? {
    get { owner.withLock { $0 } }
    set {
      if owner.withLock({ $0?.1 }) != newValue?.1 { voices.forget() }
      owner.withLock { $0 = newValue }
    }
  }

  private let nearest = NearestVoice()
  /// Who else is here, and how the user sounds in this room.
  private let voices = RoomVoices()
  private let sense: TurnSense

  private nonisolated let noise = Mutex<@Sendable () -> Bool>({ false })
  /// Whether the Mac plays something in the room. Then loudness says nothing about who is speaking: a line of a song that
  /// slipped through once made the user "somebody further away" for a whole minute.
  public nonisolated func listenThroughMusic(when isPlaying: @escaping @Sendable () -> Bool) {
    noise.withLock { $0 = isPlaying }
  }

  private nonisolated let parts = Mutex(HearingTuning())
  /// Only the voice test changes this.
  nonisolated var tuning: HearingTuning {
    get { parts.withLock { $0 } }
    set { parts.withLock { $0 = newValue } }
  }

  private nonisolated let dictating = Mutex(false)
  /// A text is being dictated: pauses are for thinking.
  nonisolated func setDictating(_ isDictating: Bool) { dictating.withLock { $0 = isDictating } }

  private nonisolated let quick = Mutex<@Sendable (String) -> Bool>({ _ in false })
  /// Says whether a text is all of a quick command that does no harm. Such a sentence is over after a much shorter pause.
  public nonisolated func endEarly(after isCommand: @escaping @Sendable (String) -> Bool) {
    quick.withLock { $0 = isCommand }
  }

  private nonisolated let isFinishing = Mutex(false)
  /// How often a sentence was ended from outside and read to its end.
  private nonisolated let finished = Mutex(0)
  /// Ends the sentence that's being spoken with the next bit of sound.
  nonisolated func finishSentence() { isFinishing.withLock { $0 = true } }
  /// The same, and comes back when it has read everything up to here. Without sound it gives up after a moment.
  nonisolated func finishSentence(within limit: Duration) async {
    let before = finished.withLock { $0 }
    finishSentence()
    let end = ContinuousClock.now + limit
    while finished.withLock({ $0 }) == before, ContinuousClock.now < end, !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(10))
    }
  }
  fileprivate nonisolated func hasFinished() { finished.withLock { $0 += 1 } }
  fileprivate nonisolated func takeFinishing() -> Bool {
    isFinishing.withLock { isFinishing in
      defer { isFinishing = false }
      return isFinishing
    }
  }

  public init(folder: URL = AppPaths.models.appending(path: "parakeet-v3")) {
    self.init(folder: folder, sense: .shared)
  }

  init(folder: URL = AppPaths.models.appending(path: "parakeet-v3"), sense: TurnSense) {
    assets = SpeechAssets(folder: folder)
    self.sense = sense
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
    // Nobody waits for it. Until it's there, the words alone say when a sentence is over.
    Task(priority: .utility) { [sense] in await sense.prepare() }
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
        nearest: self.nearest, voices: self.voices, isNoisy: self.noise.withLock { $0 },
        sense: self.sense,
        isCommand: self.quick.withLock { $0 }, tuning: self.tuning)
      var failures = Failures()
      for await input in audio {
        for frame in input.frames(of: 320) where !frame.samples.isEmpty {
          try Task.checkCancellation()
          do {
            try await session.accept(frame, isDictating: self.dictating.withLock { $0 })
            if self.takeFinishing() {
              try await session.flush()
              self.hasFinished()
            }
          } catch let error where !(error is CancellationError) {
            // The next reading has everything that this one would have had.
            guard failures.mayGoOn(at: .now()) else { throw error }
          }
        }
      }
      try Task.checkCancellation()
      try await session.flush()
    }
  }
}

/// The numbers of the listening in one place, so the voice test can try each of them by itself.
struct HearingTuning: Sendable, Hashable {
  /// At least this much sound from before the first loud moment belongs to the sentence, in samples. A soft beginning goes back
  /// further, to the quiet before it.
  var lead = 9600
  /// Results carry the time of the sound they belong to instead of the clock's, for sound that comes faster than it was spoken.
  var usesSoundTime = false
  /// Whether the melody has a say in when a sentence is over.
  var usesMelody = true
}

/// The chip all programs share says no now and then. That's no reason to stop listening, unless it goes on like that.
struct Failures {
  private var times: [MonotonicTime] = []

  mutating func mayGoOn(at now: MonotonicTime) -> Bool {
    times.removeAll { now - $0 > .seconds(30) }
    times.append(now)
    return times.count < 12
  }
}

struct Recognizers: Sendable {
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

  /// `language`: which script it may write in. A short piece by itself comes out in Cyrillic now and then.
  func decode(_ samples: [Float], language: Language? = nil) async throws -> ASRResult {
    var state = try TdtDecoderState(decoderLayers: 2)
    var padded = samples
    if padded.count < 4800 { padded += Array(repeating: 0, count: 4800 - padded.count) }
    do {
      return try await manager.transcribe(padded, decoderState: &state, language: language)
    } catch let error where !(error is CancellationError) {
      // Other programs use the same chip, and now and then it has no room for one more. Nobody should have to begin again because of that.
      try await Task.sleep(for: .milliseconds(60))
      state = try TdtDecoderState(decoderLayers: 2)
      return try await manager.transcribe(padded, decoderState: &state, language: language)
    }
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

struct ParakeetSession {
  let models: Recognizers
  let output: SpeechOutput
  private var detector = VadStreamState.initial()
  private var pending: [Float] = []
  /// The last two seconds before somebody was loud enough to notice.
  private var leading: [Float] = []
  private static let longestLead = 32_000
  private var audio: [Float] = []
  private var endpoint = Endpoint()
  private var confirmed = false
  /// How often it could have been a voice.
  private var doubtful = 0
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
  /// The same from the last sentence.
  private var usual: (level: Float, at: MonotonicTime)?
  /// How loud somebody else is, once one has been told apart. The television goes on at that level, in the shortest gaps as well.
  private var stranger: (level: Float, at: MonotonicTime)?

  private let owner: (OwnVoice, [Float]?)?
  private let nearest: NearestVoice
  private let voices: RoomVoices
  /// How loud it was while the user was certainly speaking, over music.
  private var userLevels: [Float] = []
  /// When somebody else has stopped speaking, if they were the last.
  private var otherEnded: MonotonicTime?
  private let judge: VoiceJudge?
  private let isNoisy: @Sendable () -> Bool
  private let sense: TurnSense?
  private let isCommand: @Sendable (String) -> Bool
  /// Whether the words at the last pause were a quick command.
  private var command: (text: String, isOne: Bool)?
  /// How sure the melody was at the last pause that they were through, and where that pause began.
  private var turn: (sure: Float?, at: MonotonicTime)?
  /// What the recognizer has read last: the sentence with only the user in it.
  private var lastSound: [Float] = []
  private let tuning: HearingTuning
  private var trace: HearingTrace { .shared }
  private var heardAt: MonotonicTime?
  private var soundEnd = MonotonicTime.now()
  private var now: MonotonicTime { heardAt ?? .now() }
  /// How many samples of this sentence have been cut off at the front.
  private var trimmed = 0
  /// Whose stretches were left out of the last reading.
  private var leftOut: Set<VoiceJudge.Stretch> = []
  /// The quieter ones that turned out to be somebody else.
  private var farther: Set<VoiceJudge.Stretch> = []
  /// When somebody else was last left out. For a while after that nobody new is shown before it's clear who they are.
  private var othersAt: MonotonicTime?
  /// Something was left out of the last reading.
  private var leavesOut = false
  /// Whether what's left of it is the user.
  private var speaker = TranscriptUpdate.Speaker.unknown
  /// Words of this sentence that were only written down by ear.
  private var byEar: [WordsByEar] = []
  /// What was read a second time and came out the same.
  private var readTwice: Set<String> = []
  /// The words of the last reading, with where they are in `lastSound`.
  private var lastWords: [SecondHearing.Word] = []
  /// How much of the sentence was read again for a "stop" in what was left out.
  private var searched = 0
  /// How loud it is here when nobody speaks.
  private var room: Float?
  /// How loud a sound has to be to be somebody.
  private var something: Float?
  /// Somebody else, further away, is speaking at the moment.
  private var isOtherSpeaking = false

  init(
    models: Recognizers, output: SpeechOutput, nearOnly: Bool, owner: (OwnVoice, [Float]?)? = nil,
    nearest: NearestVoice, voices: RoomVoices = RoomVoices(), followsOther: Bool = false,
    isNoisy: @escaping @Sendable () -> Bool = { false }, sense: TurnSense? = nil,
    isCommand: @escaping @Sendable (String) -> Bool, tuning: HearingTuning
  ) {
    self.isCommand = isCommand
    self.sense = tuning.usesMelody ? sense : nil
    self.isNoisy = isNoisy
    self.tuning = tuning
    self.models = models
    self.output = output
    self.nearOnly = nearOnly
    self.owner = owner
    self.nearest = nearest
    self.voices = voices
    judge = owner.map {
      VoiceJudge(
        own: $0.0, profile: $0.1, nearest: nearest, room: voices, followsOther: followsOther,
        isLenient: isNoisy())
    }
  }

  mutating func accept(_ frame: AudioChunk, isDictating: Bool = false) async throws {
    soundEnd = frame.end
    if tuning.usesSoundTime { heardAt = frame.end }
    let wasSilent = endpoint.started == nil
    // Others who go on talking must not keep the sentence open.
    if !wasSilent, await isOtherSpeaking(in: frame) {
      endpoint.feed(frame, speech: false)
    } else {
      endpoint.feed(frame, near: looksCloser ? near : nil, minimum: minimum(at: frame.end))
    }
    if wasSilent {
      leading += frame.samples
      if leading.count > Self.longestLead { leading.removeFirst(leading.count - Self.longestLead) }
      guard let started = endpoint.started else { return }
      // Most people begin more softly than they go on. What was said before it got loud enough belongs to it.
      audio = Array(leading.dropFirst(NearVoice.beginning(of: leading, lead: tuning.lead)))
      trace.note(.onset, at: started)
      trace.note(.kept, at: frame.end + .seconds(-Double(audio.count) / AudioChunk.sampleRate))
      leading.removeAll(keepingCapacity: true)
      pending = audio
    } else {
      audio += frame.samples
      pending += frame.samples
    }
    while pending.count >= VadManager.chunkSize { try await classify(at: frame.end) }
    if !confirmed, audio.count > 48_000 {
      // Three seconds of something, and nobody so far. Whoever begins now is in the last two, so nothing is thrown away with the rest.
      let extra = audio.count - 32_000
      audio.removeFirst(extra)
      endpoint.moveStart(to: frame.end + .seconds(-2))
    }
    guard let last = endpoint.lastVoice else { return }
    let quiet = frame.end - last
    if confirmed, audio.count >= 4800, decodedEnd != last,
      audio.count - decoded >= 3200 || quiet >= .milliseconds(60)
    {
      try await decode(isPause: quiet >= .milliseconds(60), isDictating: isDictating)
    }
    // The "x" of "checkbox" is too quiet to count as a voice, so it's read once more with it.
    if confirmed, near != nil, decodedEnd == last, !hasReadEnding,
      quiet >= .milliseconds(20 * NearVoice.after)
    {
      try await decode(isPause: true, isDictating: isDictating)
      hasReadEnding = true
    }
    if confirmed, !isDictating, quiet >= .milliseconds(200), turn?.at != last {
      // The pause itself belongs to it, but not what others say in it.
      let pause = [Float](repeating: 0, count: 3200)
      turn = (await sense?.finished(lastSound.suffix(128_000 - pause.count) + pause), last)
    }
    let sure = turn?.at == last ? turn?.sure : nil
    if confirmed, quiet >= Endpoint.thinkingPause, announced != last,
      Endpoint.isLikelyOver(words.final),
      words.final.hasSuffix("?") || (sure ?? 1) >= Endpoint.unfinished
    {
      announced = last
      try await hearAgain(isEnd: true)
      var update = TranscriptUpdate(
        utterance: id, stableText: join(prefix, words.final), at: now)
      update.isLikelyOver = true
      (update.speaker, update.byEar) = (speaker, byEar)
      output.yield(.transcript(update))
    }
    if confirmed, !isDictating, quiet >= .milliseconds(200), command?.text != words.text {
      command = (words.text, isCommand(join(prefix, words.text)))
    }
    if endpoint.isComplete(
      at: frame.end, text: words.text, isDictating: isDictating, turn: sure,
      isCommand: command?.text == words.text && command?.isOne == true)
    {
      let melody = sure.map { String(format: ", melody %.2f", $0) } ?? ""
      trace.note(
        .over(
          pause: quiet.seconds,
          why: Endpoint.reason(for: words.text, isDictating: isDictating) + melody),
        at: frame.end)
      try await flush(isDictating: isDictating)
    }
  }

  private mutating func classify(at time: MonotonicTime) async throws {
    let count = min(pending.count, VadManager.chunkSize)
    guard count > 0 else { return }
    var window = Array(pending.prefix(count))
    pending.removeFirst(count)
    window += Array(repeating: 0, count: VadManager.chunkSize - count)
    let result = try await models.vad.processStreamingChunk(window, state: detector)
    detector = result.state
    // Softly spoken, but spoken: the sentence isn't over yet.
    if result.probability >= 0.4 { endpoint.softWasVoice() }
    if !confirmed, result.probability >= 0.45 { doubtful += 1 }
    // Whoever speaks reaches 1.0, however softly. A key or a chair came to 0.48 once, and the recognizer made three words of it. Nothing
    // is lost by waiting for the next quarter of a second.
    if !confirmed, result.probability >= 0.7 || doubtful > 1, let start = endpoint.started {
      confirmed = true
      id += 1
      trace.note(.confirmed, at: time)
      output.yield(.speechStarted(at: start))
    }
  }

  private mutating func decode(isPause: Bool, isDictating: Bool = false, isEnd: Bool = false)
    async throws
  {
    if tuning.usesSoundTime { await judge?.catchUp() }
    let heard = await userVoice(
      isPause: isPause, holdsBack: isDictating && !isEnd, isEnd: isEnd)
    if leavesOut { try await searchForStop(isPause: isPause) }
    guard let sound = heard else {
      words = WordCommitment()
      (decoded, decodedEnd, hasReadEnding) = (audio.count, endpoint.lastVoice, true)
      return
    }
    let result = try await models.decode(sound)
    try Task.checkCancellation()
    lastSound = sound
    decoded = audio.count
    decodedEnd = endpoint.lastVoice
    hasReadEnding = false
    words.update(result.text, isPause: isPause)
    lastWords = SecondHearing.words(of: result.tokenTimings ?? [])
    // A long dictation forgets the sound of its beginning, so there it's done on the way. The last word may not be over yet.
    if isPause, isDictating { try await hearAgain(isEnd: isEnd) }
    if !words.text.isEmpty {
      trace.note(.words(join(prefix, words.text)))
      var update = TranscriptUpdate(
        utterance: id, stableText: join(prefix, words.stable.joined(separator: " ")),
        volatileText: words.draft.joined(separator: " "), at: now, leavesOut: leavesOut)
      update.speaker = speaker
      output.yield(.transcript(update))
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

  /// Reads the pieces it wasn't sure of once more, each by itself. A few at most: whoever mumbles would wait for it otherwise.
  private mutating func hearAgain(isEnd: Bool) async throws {
    // "Open Safari" is clear, however softly it was said.
    guard command?.isOne != true || command?.text != words.text else { return }
    let parts = SecondHearing.parts(of: lastWords, length: Double(lastSound.count) / 16_000)
      .filter { part in
        let heard = SecondHearing.text(of: lastWords[part.words])
        return (isEnd || part.words.upperBound < lastWords.count)
          && !readTwice.contains(heard) && !byEar.contains { $0.heard == heard }
      }
    for part in parts.suffix(3) {
      if let words = try await SecondHearing.read(part, of: lastWords, in: lastSound, models) {
        byEar.append(words)
      } else {
        readTwice.insert(SecondHearing.text(of: lastWords[part.words]))
      }
    }
  }

  /// "KAIDO, STOP!" Whoever shouts sounds like somebody else, and then the one word that matters most would be left out. So what's left out is read
  /// once more, for this word only.
  private mutating func searchForStop(isPause: Bool) async throws {
    guard isPause || audio.count - searched >= 8000, audio.count > searched else { return }
    searched = audio.count
    let text = try await models.decode(Array(audio.suffix(64_000))).text
    guard StopWish.find(in: text) != nil else { return }
    let isCalled = text.split { !$0.isLetter }.contains { QuitWish.isTheApp(String($0)) }
    // Without a voice to compare with it could be a film. Then it takes the name.
    let mayBeUser = await judge?.mayBeUser ?? false
    guard isCalled || mayBeUser else { return }
    trace.note(.words("(overheard) " + text))
    output.yield(.stopOverheard)
  }

  // MARK: Who is it?

  /// Loudness says something about who is speaking. Over music it doesn't.
  private var looksCloser: Bool { nearOnly && !isNoisy() }

  /// The recording with only the user in it, as far as that's known by now. Nil when it's all somebody else. What nobody can tell apart
  /// stays: a word of the user's that gets lost is worse than one of somebody else's that gets in.
  ///
  /// `holdsBack`: with somebody else in the room, whoever begins to speak isn't shown before it's clear that it's the user. In a dictation
  /// words that come and go are worse than words that come a little later. At the end everything counts that nobody could tell.
  private mutating func userVoice(isPause: Bool, holdsBack: Bool, isEnd: Bool) async -> [Float]? {
    leavesOut = false
    var levels = NearVoice.levels(of: audio)
    var sound = audio
    // Whoever has taught it their voice is known however loud somebody else is. That comes first, or one loud "oh no" from beside the
    // microphone would make the user the quiet one.
    if owner?.1 != nil, let judge {
      // The same for the whole sentence, or the stretches would move a little with every reading.
      // Low enough for every word, and high enough that the echo of one doesn't reach the next speaker.
      let own = NearVoice.reference(levels)
      // Somebody across the room is quiet from beginning to end. Measured by the user's own voice there'd be nothing to look at.
      let isSoft = usual.map { usual in own.map { $0 < usual.level - 14 } ?? false } ?? false
      let loud = isSoft ? own : usual?.level ?? own
      // The hum of the room is the same as in the last sentence. One that begins without any quiet before it says nothing about it.
      let hum = min(NearVoice.hum(levels), (room ?? 0) + 0.2)
      room = hum
      var something = something ?? max(hum + 12, (loud ?? -36) - 23)
      // A television that fills every pause would make one long stretch of two people.
      if let stranger { something = max(something, min(stranger.level + 6, (loud ?? -24) - 12)) }
      // Half a word doesn't say yet how loud the user is.
      if usual != nil && own != nil && !isSoft || audio.count > 24_000 {
        self.something = something
      }
      let stretches = VoiceJudge.stretches(
        levels, above: something, offset: trimmed, isOver: isPause, pause: 10)
      let beginning =
        trimmed == 0 ? VoiceJudge.beginning(levels, above: something, offset: trimmed) : nil
      await judge.look(at: stretches, in: audio, offset: trimmed)
      if let beginning, stretches.isEmpty {
        await judge.look(at: [beginning], in: audio, offset: trimmed)
      }
      let others = await judge.others(
        among: stretches, in: audio, offset: trimmed, isOver: isEnd)
      speaker = await judge.speaker(among: stretches, without: others, beginning: beginning)
      userLevels =
        looksCloser
        ? []
        : await judge.theirs(among: stretches, without: others).flatMap { stretch in
          levels[
            clamped: (stretch.start - trimmed) / NearVoice.frame..<(stretch.end - trimmed)
              / NearVoice.frame]
        }
      if !others.subtracting(leftOut).isEmpty {
        // Words of somebody else may already count as certain. They go.
        words = WordCommitment()
      }
      leftOut = others
      if !others.isEmpty {
        noticeOther()
        trace.note(.silenced(.otherVoice, seconds: others.reduce(0) { $0 + $1.seconds }))
        guard let rest = Self.without(others, sound, stretches, trimmed) else { return nil }
        sound = rest
        levels = NearVoice.levels(of: sound)
        // If they were the last to speak, the user has been silent since then.
        let trailing = stretches.reversed().prefix { others.contains($0) }
        if let first = trailing.last, let last = trailing.first,
          last.end - trimmed + 14 * NearVoice.frame >= audio.count
        {
          let ago = Double(audio.count - (first.start - trimmed)) / AudioChunk.sampleRate
          endpoint.takeBack(to: soundEnd + .seconds(-ago))
        }
      }
    }
    if holdsBack, let othersAt, now - othersAt < .seconds(45) {
      sound = await withoutNewcomer(sound, levels)
    }
    guard let level = NearVoice.reference(levels) else { return sound }
    near = level
    guard looksCloser else {
      // Over music only what's certainly the user says how loud they are. What's much quieter is the video that's playing, or somebody else.
      guard nearOnly, speaker == .user, let theirs = NearVoice.reference(userLevels) else {
        return sound
      }
      near = theirs
      sound = await withoutFarther(sound, levels, theirs)
      if !farther.isEmpty { noticeOther() }
      return sound
    }
    let all = VoiceJudge.stretches(
      levels, above: level - NearVoice.margin, offset: trimmed, isOver: isPause)
    if await isFurtherAway(NearVoice.ofOneWord(levels) ?? level, all) {
      trace.note(
        .silenced(.quieterThanBefore, seconds: Double(audio.count) / AudioChunk.sampleRate))
      isOtherSpeaking = true
      noticeOther()
      return nil
    }
    if !isStranger(level) { await judge?.learn(from: all, at: level, in: audio, offset: trimmed) }
    sound = await withoutFarther(sound, levels, level)
    if !farther.isEmpty { noticeOther() }
    return sound
  }

  private mutating func noticeOther() { (othersAt, leavesOut) = (now, true) }

  /// The last stretch of speech as long as nobody knows whose it is.
  private func withoutNewcomer(_ sound: [Float], _ levels: [Float]) async -> [Float] {
    let least = max(NearVoice.hum(levels) + 9, -62)
    let runs = VoiceJudge.stretches(levels, above: least, offset: 0, isOver: false, whole: true)
    guard let judge, let last = runs.last, last.seconds < 1.4,
      last.end + 14 * NearVoice.frame >= levels.count * NearVoice.frame,
      await judge.isUser(from: trimmed + last.start, in: audio, offset: trimmed) != true
    else { return sound }
    return Self.without([last], sound, [], 0) ?? sound
  }

  /// About as loud as somebody who has been told apart from the user lately.
  private func isStranger(_ level: Float) -> Bool {
    guard let stranger, let now = endpoint.lastVoice, now - stranger.at < NearVoice.memory else {
      return false
    }
    return level < stranger.level + 4
  }

  /// A whole sentence that's much quieter than the last one, and in another voice.
  private func isFurtherAway(_ level: Float, _ stretches: [VoiceJudge.Stretch]) async -> Bool {
    guard let usual, level < usual.level - NearVoice.margin else { return false }
    let canCompare = await judge?.canCompare(at: usual.level) ?? false
    if canCompare, let judge,
      let verdict = await judge.isSomebodyElse(
        stretches.filter { $0.seconds >= 0.8 }, in: audio, offset: trimmed)
    {
      return verdict
    }
    if isStranger(level) { return true }
    if canCompare { return false }
    // Nobody can compare the voices. Only what's clearly across the room counts as that.
    guard let now = endpoint.lastVoice, now - usual.at < NearVoice.memory else { return false }
    return level < usual.level - NearVoice.far - 2
  }

  /// Takes out what's quieter than the near voice and somebody else.
  private mutating func withoutFarther(
    _ sound: [Float], _ levels: [Float], _ level: Float
  ) async -> [Float] {
    var others: Set<VoiceJudge.Stretch> = []
    var isLast = false
    let canCompare = await judge?.canCompare(at: level) ?? false
    for run in NearVoice.quieter(levels, reference: level) {
      let stretch = VoiceJudge.Stretch(
        start: trimmed + run.start * NearVoice.frame, end: trimmed + run.end * NearVoice.frame)
      let isFar = run.level < level - NearVoice.far && run.seconds >= 0.6
      var verdict: Bool?
      if canCompare, let judge {
        verdict = await judge.isSomebodyElse(
          VoiceJudge.pieces(of: stretch, isComplete: !run.isLast), in: audio, offset: trimmed,
          isFar: isFar)
      }
      // The voices don't settle it. Across the room, or as loud as somebody who has been told apart already: then it's not the user. The
      // end of a word right behind their others is theirs, however quiet.
      if verdict == nil {
        let mayBeWord = run.level > level - NearVoice.far && run.seconds < 0.5 && run.isBeside
        verdict = isFar || !mayBeWord && isStranger(run.level)
      }
      if verdict == true {
        others.insert(stretch)
        if run.seconds >= 0.6, let now = endpoint.lastVoice { stranger = (run.level, now) }
        if run.isLast {
          isLast = true
          let ago = Double(audio.count - run.start * NearVoice.frame) / AudioChunk.sampleRate
          endpoint.takeBack(to: soundEnd + .seconds(-ago))
        }
      } else {
        isLast = false
      }
    }
    isOtherSpeaking = isLast
    // One that has only become longer isn't new.
    let isNew = others.contains { one in
      !farther.contains { $0.start < one.end && one.start < $0.end }
    }
    if isNew {
      if !words.text.isEmpty { trace.note(.lost(.furtherAway, seconds: 0, words: words.text)) }
      // Their words may already count as certain. They go.
      words = WordCommitment()
    }
    farther = others
    guard !others.isEmpty else { return sound }
    trace.note(.silenced(.furtherAway, seconds: others.reduce(0) { $0 + $1.seconds }))
    return Self.without(others, sound, [], trimmed) ?? sound
  }

  private func isOtherSpeaking(in frame: AudioChunk) async -> Bool {
    if isOtherSpeaking {
      // Until the near voice is back.
      guard let near else { return true }
      return NearVoice.level(ofPower: frame.rms * frame.rms) < near - NearVoice.margin
    }
    return await judge?.isOtherSpeaking ?? false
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

  /// How loud a sound has to be to begin a sentence. Only when nobody can compare voices, and then only what's across the room is too quiet.
  private func minimum(at time: MonotonicTime) -> Float {
    guard looksCloser, near == nil, owner == nil, let usual, time - usual.at < NearVoice.memory
    else { return 0 }
    return pow(10, (usual.level - NearVoice.far - 2) / 20)
  }

  mutating func flush(isDictating: Bool = false) async throws {
    guard let last = endpoint.lastVoice, endpoint.started != nil else { return }
    while !confirmed, !pending.isEmpty { try await classify(at: last) }
    if confirmed {
      if decodedEnd != last || isDictating {
        try await decode(isPause: true, isDictating: isDictating, isEnd: true)
      }
      if let judge {
        // Mostly it has long been decided: the pause before this was longer. What others said in that pause is new.
        await judge.finish(within: .milliseconds(200))
        var tries = 0
        while await judge.hasNews, tries < 3 {
          let before = (leftOut, farther)
          try await decode(isPause: true, isEnd: true)
          tries += 1
          guard await judge.isOpen || before != (leftOut, farther) else { break }
          await judge.finish(within: .milliseconds(350))
          guard owner?.1 != nil else { break }
        }
      }
      // The end of what somebody else said, too short to tell whose it is. Whatever sounds like an order still counts.
      if let otherEnded, let started = endpoint.started, started - otherEnded < .seconds(2),
        await judge?.hasLooked == false,
        !OrderWords.isOne(words.final), !OrderWords.isAnswer(words.final),
        StopWish.find(in: words.final) == nil
      {
        trace.note(.lost(.otherVoice, seconds: 0, words: words.final))
        (words, leavesOut) = (WordCommitment(), true)
      }
      try await hearAgain(isEnd: true)
      output.yield(.speechEnded(at: last))
      var update = TranscriptUpdate(
        utterance: id, stableText: join(prefix, words.final), isFinal: true, at: now,
        speechEndedAt: last, leavesOut: leavesOut)
      update.speaker = speaker
      update.byEar = byEar.filter { update.text.contains($0.heard) }
      output.yield(.transcript(update))
    }
    let isOther = await judge?.endsWithOther ?? false
    let end = now
    reset(followsOther: isOther)
    otherEnded = isOther ? end : nil
  }

  private func join(_ a: String, _ b: String) -> String {
    [a, b].filter { !$0.isEmpty }.joined(separator: " ")
  }

  private mutating func reset(followsOther: Bool = false) {
    let previous = id
    let (othersAt, room) = (othersAt, room)
    var usual = usual
    let stranger = stranger
    if let near, let last = endpoint.lastVoice, !words.final.isEmpty { usual = (near, last) }
    self = ParakeetSession(
      models: models, output: output, nearOnly: nearOnly, owner: owner, nearest: nearest,
      voices: voices,
      followsOther: followsOther, isNoisy: isNoisy, sense: sense, isCommand: isCommand,
      tuning: tuning)
    id = previous
    self.usual = usual
    self.stranger = stranger
    (self.othersAt, self.room) = (othersAt, room)
  }
}
