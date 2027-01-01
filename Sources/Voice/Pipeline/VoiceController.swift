import os
import Foundation
import Synchronization
import WingsuitCore

/// Owns the logical listening session. A muted session keeps its place in the UI,
/// but owns neither a live microphone nor an in-flight recognition stream.
public actor VoiceController: VoiceControlling {
  private struct Status: Sendable {
    var listening = false
    var muted = false
  }
  private let settings: any SettingsStoring
  private let source: any AudioSource
  private let preferred: (any SpeechEngine)?
  private let system: any SpeechEngine
  private let speaker: any SpeechSynthesizing
  private let notice: @Sendable (String) -> Void
  private let feed = Broadcaster<VoiceEvent>()
  private nonisolated let status = Mutex(Status())
  private var engine: (any SpeechEngine)?
  private var selection: SpeechEngineKind?
  private var warming: Task<any SpeechEngine, any Error>?
  private var generation = 0
  private var requested = false
  private var opening: Task<AsyncStream<AudioChunk>, any Error>?
  /// When the shortcut was pressed.
  private nonisolated let pressed = Mutex<MonotonicTime?>(nil)
  /// Closes a microphone that was opened for the shortcut, and that nobody has asked for after all.
  private var early: Task<Void, Never>?
  private let earlyLimit: Duration
  private var closing: Task<Void, Never>?
  private var capture: Task<Void, Never>?
  private var recognition: Task<Void, Never>?
  private var streamID: Int?
  private var utterance = 0
  private var reply = 0
  private var speaking = false
  private var filter = ReplyFilter()
  private var onset = Interruption()
  private var finalSeen = false
  private var recovering = false
  private var watch: NameWatch?
  private var wantsName = false
  private var context = SpokenContext()
  private let isCommon: @MainActor @Sendable (String) -> Bool
  private let own: OwnVoice?
  /// Nil with a source that has no loudspeaker beside it.
  private let echo: EchoGuard?
  /// Whether the user is on the phone in another app.
  private let isOnCall: @Sendable () -> Bool
  private var wasOnCall = false
  /// The utterance that has the app's name in it.
  private var addressed: Int?
  private var calls: Task<Void, Never>?
  /// What plays is too loud to hear anybody.
  private var isDrowned = false
  /// It began while nobody could be heard, so it's the song, also when it ends after the music was turned down.
  private var (beganDrowned, sung) = (false, Int?.none)

  public init(
    settings: any SettingsStoring, source: (any AudioSource)? = nil,
    parakeet: (any SpeechEngine)? = ParakeetEngine(),
    system: any SpeechEngine = SystemSpeechEngine(),
    synthesizer: any SpeechSynthesizing = Synthesizer(),
    own: OwnVoice? = nil,
    isCommon: @escaping @MainActor @Sendable (String) -> Bool = { _ in false },
    isOnCall: (@Sendable () -> Bool)? = nil,
    notice: @escaping @Sendable (String) -> Void = { _ in
      Log.voice.notice("Using installed system speech.")
    }
  ) {
    let lowers: SoundDucker? = settings.current.lowersMusic ? .shared : nil
    self.init(
      settings: settings, source: source, echo: source == nil ? EchoGuard(ducker: lowers) : nil,
      parakeet: parakeet, system: system, synthesizer: synthesizer, own: own, isCommon: isCommon,
      isOnCall: isOnCall, notice: notice)
  }

  init(
    settings: any SettingsStoring, source: (any AudioSource)?, echo: EchoGuard?,
    parakeet: (any SpeechEngine)? = ParakeetEngine(),
    system: any SpeechEngine = SystemSpeechEngine(),
    synthesizer: any SpeechSynthesizing = Synthesizer(),
    own: OwnVoice? = nil,
    isCommon: @escaping @MainActor @Sendable (String) -> Bool = { _ in false },
    isOnCall: (@Sendable () -> Bool)? = nil, earlyLimit: Duration = .seconds(3),
    notice: @escaping @Sendable (String) -> Void = { _ in
      Log.voice.notice("Using installed system speech.")
    }
  ) {
    self.settings = settings
    self.earlyLimit = earlyLimit
    // Only somebody who has answers read out needs them taken out of the recording again.
    self.source =
      source
      ?? MicrophoneSource(
        cancelsEcho: { [settings] in settings.current.spokenReplies },
        sparesHeadphones: { [settings] in settings.current.sparesHeadphones })
    self.preferred = parakeet
    self.system = system
    speaker = synthesizer
    self.isCommon = isCommon
    self.own = own
    self.echo = echo
    // A source of its own is a test or a file, and nobody phones there.
    let isAlone = source != nil
    self.isOnCall = isOnCall ?? { !isAlone && OtherApps.now().isOnCall }
    self.notice = notice
  }

  public nonisolated var isListening: Bool { status.withLock { $0.listening } }
  public nonisolated var isMuted: Bool { status.withLock { $0.muted } }
  public nonisolated func events() -> AsyncStream<VoiceEvent> { feed.subscribe() }

  public func expect(_ context: SpokenContext) async {
    self.context = context
    (engine as? ParakeetEngine)?.setDictating(context.isDictating || context.isExplaining)
    echo?.isUsersTurn(
      context.isDictating || context.isExplaining || context.isDeciding || context.isAnswering)
  }

  public func listenClosely() async {
    // What was heard until now is the song. The user's sentence begins here.
    (engine as? ParakeetEngine)?.finishSentence()
    echo?.listenClosely()
    lookAround()
  }

  public func answered() async { echo?.answered() }

  public func finishSentence() async {
    guard isListening, !isMuted else { return }
    await (engine as? ParakeetEngine)?.finishSentence(within: .seconds(4))
  }

  public func prepare() async throws {
    // Without the file for it, voices just aren't compared.
    Task { [own] in try? await own?.prepare() }
    let choice = settings.current.speechEngine
    if let warming {
      engine = try await warming.value
      return
    }
    if selection == choice, let engine {
      if engine.info.kind == choice || isListening { return }
      guard let preferred, await preferred.isInstalled else { return }
    }
    let job = Task { [preferred, system, notice] () throws -> any SpeechEngine in
      if choice == .parakeet, let preferred {
        do {
          if let local = preferred as? ParakeetEngine {
            try await local.prepareInstalled()
          } else {
            guard await preferred.isInstalled else { throw VoiceError.modelNotInstalled }
            try await preferred.prepare { _ in }
          }
          return preferred
        } catch {
          await preferred.unload()
          try Task.checkCancellation()
        }
      }
      try await system.prepare { _ in }
      if choice == .parakeet {
        notice("Parakeet is unavailable. Using system speech.")
      }
      return system
    }
    warming = job
    defer { warming = nil }
    engine = try await job.value
    selection = choice
  }

  public nonisolated func willListen(since time: MonotonicTime) {
    pressed.withLock { $0 = time }
    Task(priority: .userInitiated) { await self.openEarly() }
  }

  private func openEarly() {
    guard !requested, !isListening, !isMuted, opening == nil else { return }
    openMicrophone()
    early = Task { [weak self, earlyLimit] in
      do { try await Task.sleep(for: earlyLimit) } catch { return }
      await self?.closeEarly()
    }
  }

  private func closeEarly() async {
    guard !requested, opening != nil else { return }
    await closeInput()
    if wantsName { await listenForName(true) }
  }

  /// Everything that's heard from now on waits in the stream until somebody reads it.
  @discardableResult
  private func openMicrophone() -> Task<AsyncStream<AudioChunk>, any Error> {
    if let opening { return opening }
    // Called by its name, the app hears the sentence from its first word on, over the microphone that's open already.
    let called = watch
    watch = nil
    let since = pressed.withLock { time in
      defer { time = nil }
      return time ?? .now()
    }
    let start = Task { [source, closing] in
      await closing?.value
      if let called { return called.handOver(since: since) }
      return try await source.start()
    }
    opening = start
    return start
  }

  public func startListening() async throws {
    if isListening || requested { return }
    requested = true
    early?.cancel()
    generation += 1
    let ticket = generation
    do {
      // The microphone first: loading the recognizer may take seconds, and what's said meanwhile counts.
      if !isMuted { openMicrophone() }
      try await prepare()
      try Task.checkCancellation()
      guard ticket == generation else { return }
      if isMuted { return listening(true) }
      try await begin(ticket)
    } catch {
      guard ticket == generation else { return }
      if error is CancellationError {
        await stopListening()
        throw error
      }
      let failure = error as? VoiceError ?? .engineFailed("Could not start voice input.")
      await fail(failure)
      throw failure
    }
  }

  private func begin(_ ticket: Int) async throws {
    await closing?.value
    guard generation == ticket else { return }
    guard let engine else { throw VoiceError.modelNotInstalled }
    if let engine = engine as? ParakeetEngine {
      let settings = settings.current
      engine.hearsOnlyNearVoice = settings.hearsOnlyNearVoice
      engine.setDictating(context.isDictating || context.isExplaining)
      engine.listenThroughMusic { [echo] in echo?.isActive ?? false }
      engine.ownVoice = own.map { ($0, settings.hearsOnlyOwnVoice ? settings.voiceProfile : nil) }
    }
    let raw = try await openMicrophone().value
    let audio = echo?.clean(raw) ?? raw
    guard generation == ticket else { return }
    opening = nil
    try Task.checkCancellation()
    let (stream, sink) = AsyncStream<AudioChunk>.makeStream(bufferingPolicy: .bufferingOldest(2048))
    listening(true)
    streamID = nil
    finalSeen = false
    onset = Interruption()
    recognition = Task { [weak self] in
      do {
        for try await event in engine.transcribe(stream) {
          guard !Task.isCancelled else { return }
          await self?.receive(event, ticket)
        }
        await self?.ended(ticket, error: nil)
      } catch {
        await self?.ended(
          ticket, error: error as? VoiceError ?? .engineFailed("Recognition stopped."))
      }
    }
    capture = Task { [weak self] in
      defer { sink.finish() }
      var meter = SoundMeter()
      for await frame in audio {
        guard !Task.isCancelled else { return }
        for slice in frame.frames(of: 320) {
          await self?.inspect(slice, sound: meter.measure(slice), ticket)
        }
        guard !Task.isCancelled else { return }
        if case .dropped = sink.yield(frame) {
          await self?.ended(ticket, error: .engineFailed("Voice input fell behind. Try again."))
          return
        }
      }
    }
  }

  private func inspect(_ frame: AudioChunk, sound: SoundMeter.Reading?, _ ticket: Int) async {
    guard generation == ticket else { return }
    if let sound {
      feed.send(.level(sound.level))
      if let pitch = sound.pitch { feed.send(.pitch(pitch)) }
    }
    if onset.detect(frame, speaking: speaking) { await interrupt(ticket) }
  }

  private func interrupt(_ ticket: Int) async {
    guard speaking else { return }
    await stopSpeaking()
    if ticket == generation { feed.send(.bargeIn) }
  }

  private func receive(_ event: SpeechEvent, _ ticket: Int) async {
    guard generation == ticket, !isMuted else { return }
    switch event {
    case .stopOverheard:
      lookAround()
      // On the phone "stop" is for whoever is at the other end, unless it's called by its name.
      if !wasOnCall { feed.send(.stopOverheard) }
    case .speechStarted(let time):
      // Over loud music it's the singer. Nothing stops for them.
      beganDrowned = echo?.isDeaf ?? false
      guard !beganDrowned else { return }
      echo?.makeRoom()
      filter.speechStarted(at: time)
      await interrupt(ticket)
      guard generation == ticket else { return }
      if engine?.info.kind == .system { HearingTrace.shared.note(.onset, at: time) }
      feed.send(.speechStarted(at: time))
    case .speechEnded(let time):
      feed.send(.speechEnded(at: time))
    case .transcript(var update):
      if streamID != update.utterance {
        streamID = update.utterance
        utterance += 1
        finalSeen = false
        sung = beganDrowned ? utterance : nil
      }
      guard !finalSeen else { return }
      finalSeen = update.isFinal
      guard filter.allows(update) else {
        if update.isFinal {
          HearingTrace.shared.note(.lost(.ownReply, seconds: 0, words: update.text))
        }
        return
      }
      // A scrap of a song now and then looks like a word.
      if echo?.isActive == true, !context.isDeciding, !context.isAnswering,
        SongScraps.isOne(update.text)
      {
        if update.isFinal {
          Log.voice.notice("Left out a scrap of a song.")
          HearingTrace.shared.note(.lost(.song, seconds: 0, words: update.text))
          // Whoever heard the beginning of it has to know that it's over.
          update.utterance = utterance
          (update.stableText, update.volatileText) = ("", "")
          feed.send(.transcript(update))
        }
        return
      }
      if !update.text.isEmpty { echo?.makeRoom() }
      update.utterance = utterance
      let vocabulary = Vocabulary.ofUser(settings.current)
      update.stableText = vocabulary.corrected(update.stableText)
      update.volatileText = vocabulary.corrected(update.volatileText)
      // Known by the words around it, so there has to be a pause.
      if update.volatileText.isEmpty { update.stableText = Mishearing.corrected(update.stableText) }
      let isForUs = isAddressed(update)
      update = await understood(update)
      if update.isFinal {
        HearingTrace.shared.note(
          isForUs
            ? .final(update.text)
            : .lost(isDrowned ? .song : .notAddressed, seconds: 0, words: update.text))
      }
      guard generation == ticket, isForUs else { return }
      if update.isFinal, !update.text.isEmpty { echo?.heard() }
      if update.isFinal, let end = update.speechEndedAt, update.at >= end {
        // The wait is on purpose. What counts is how late the text is after it.
        let patience =
          context.isDictating
          ? Endpoint.dictationPatience(after: update.text) : Endpoint.patience(after: update.text)
        let due = min(end + patience, update.at)
        LatencyRecorder.shared.record(.speechEndToFinal, from: due, to: update.at)
      }
      feed.send(.transcript(update))
    }
  }

  /// On the phone, most of what the user says is for somebody else. What isn't is said with the app's name.
  /// Over loud music nearly all of it is the song.
  private func isAddressed(_ update: TranscriptUpdate) -> Bool {
    lookAround()
    // Dictation was asked for, and is about nothing else.
    guard wasOnCall || isDrowned || sung == update.utterance, !context.isDictating,
      addressed != update.utterance
    else { return true }
    // Over a song their own voice is enough, however loud it is. Without a voice it knows, it takes the app's name. On the phone it always does.
    let isTheirs =
      !wasOnCall
      && (update.speaker == .user || update.speaker == .likely && OrderWords.isOne(update.text))
    guard isTheirs || WakePhrase.addresses(update.text) else {
      if isDrowned { sung = update.utterance }
      return false
    }
    addressed = update.utterance
    if isDrowned { echo?.listenClosely() }
    return true
  }

  private func lookAround() {
    let isCall = isOnCall()
    if isCall != wasOnCall {
      wasOnCall = isCall
      feed.send(.onCall(isCall))
    }
    let isDeaf = echo?.isDeaf ?? false
    if isDeaf != isDrowned {
      isDrowned = isDeaf
      feed.send(.overMusic(isDeaf))
    }
  }

  /// Reads the words with the screen in mind. "It prove" with a card open is "Approve", in the box as well.
  private func understood(_ update: TranscriptUpdate) async -> TranscriptUpdate {
    let (context, isCommon) = (context, isCommon)
    guard context != SpokenContext() else { return update }
    return await MainActor.run {
      var update = update
      if context.isDeciding, let answer = SpokenContext.answer(in: update.text) {
        update.stableText = answer
        update.volatileText = ""
      } else {
        update.stableText = context.read(update.stableText, isCommon: isCommon)
        update.volatileText = context.read(update.volatileText, isCommon: isCommon)
      }
      return update
    }
  }

  private func ended(_ ticket: Int, error: VoiceError?) async {
    guard ticket == generation else { return }
    if let error {
      guard engine?.info.kind == .parakeet, !recovering else { return await fail(error) }
      recovering = true
      Task { await self.recover(ticket) }
      return
    }
    if source is MicrophoneSource { return await fail(.noInputDevice) }
    await stopListening()
  }

  private func recover(_ ticket: Int) async {
    defer { recovering = false }
    guard generation == ticket else { return }
    await closeInput()
    guard ticket + 1 == generation else { return }
    await preferred?.unload()
    do {
      try await system.prepare { _ in }
      guard ticket + 1 == generation else { return }
      engine = system
      notice("Recognition stopped. Using system speech. Please repeat your request.")
      try await begin(ticket + 1)
    } catch {
      if ticket + 1 == generation { await fail(error as? VoiceError ?? .modelNotInstalled) }
    }
  }

  private func fail(_ error: VoiceError) async {
    feed.send(.failed(error))
    await stopListening()
  }

  private func listening(_ value: Bool) {
    guard value != isListening else { return }
    status.withLock { $0.listening = value }
    feed.send(.listening(value))
    calls?.cancel()
    (wasOnCall, isDrowned, addressed) = (false, false, nil)
    (beganDrowned, sung) = (false, nil)
    guard value else { return }
    // Said on the bar before anybody wonders why it doesn't answer.
    calls = Task { [weak self] in
      while !Task.isCancelled {
        await self?.lookAround()
        try? await Task.sleep(for: .milliseconds(500))
      }
    }
  }

  private func closeInput() async {
    generation += 1
    recognition?.cancel()
    capture?.cancel()
    recognition = nil
    capture = nil
    opening?.cancel()
    let drain = Task { [source, opening, closing] in
      await closing?.value
      _ = await opening?.result
      await source.stop()
    }
    opening = nil
    closing = drain
    await drain.value
  }

  // MARK: Hey Kaido

  public func listenForName(_ isOn: Bool) async {
    wantsName = isOn
    guard isOn else {
      guard let watch else { return }
      self.watch = nil
      watch.stop()
      // Unless the app itself listens by now.
      if !requested { await source.stop() }
      return
    }
    guard watch == nil, !requested, !isMuted else { return }
    await closing?.value
    try? await prepare()
    // Only the recognizer on this Mac is quick enough to look at every beginning of a sentence.
    guard wantsName, watch == nil, !requested, let engine = engine as? any WordReading,
      let sound = try? await source.start()
    else { return }
    guard wantsName, watch == nil, !requested else {
      // Switched off or locked while the microphone was starting.
      if watch == nil, !requested { await source.stop() }
      return
    }
    let watch = NameWatch()
    self.watch = watch
    watch.start(
      sound, read: { await engine.words(in: $0) }, called: { [feed] in feed.send(.called) },
      ended: { [weak self] in await self?.watchEnded(watch) })
  }

  /// The microphone went away, such as with headphones that were put in their case.
  private func watchEnded(_ ended: NameWatch) async {
    guard watch === ended else { return }
    watch = nil
    try? await Task.sleep(for: .seconds(2))
    if wantsName { await listenForName(true) }
  }

  public func stopListening() async {
    requested = false
    listening(false)
    await closeInput()
  }

  /// What somebody says in a recording, such as a voice message. Nil when nothing was understood, or when no recognizer is there.
  public func words(in recording: Data) async -> String? {
    guard let samples = try? Recording.samples(of: recording), samples.count > 3200 else {
      return nil
    }
    try? await prepare()
    if let local = engine as? ParakeetEngine { return await local.words(in: samples) }
    guard let engine else { return nil }
    // It wants to hear it as if it were spoken now, only faster, with a pause at the end.
    let start = MonotonicTime.now()
    let sound = samples + [Float](repeating: 0, count: 48_000)
    let stream = AsyncStream<AudioChunk> { stream in
      for at in stride(from: 0, to: sound.count, by: 1600) {
        stream.yield(
          AudioChunk(
            samples: Array(sound[at..<min(at + 1600, sound.count)]),
            startedAt: start + .seconds(Double(at) / 16_000)))
      }
      stream.finish()
    }
    var said: [String] = []
    do {
      for try await event in engine.transcribe(stream) {
        if case .transcript(let update) = event, update.isFinal { said.append(update.text) }
      }
    } catch { if said.isEmpty { return nil } }
    return said.isEmpty ? nil : said.joined(separator: " ")
  }

  public func setMuted(_ muted: Bool) async {
    guard isMuted != muted else { return }
    status.withLock { $0.muted = muted }
    feed.send(.muted(muted))
    if muted {
      if requested { listening(true) }
      await closeInput()
    } else if requested {
      generation += 1
      let ticket = generation
      do {
        openMicrophone()
        try await prepare()
        try await begin(ticket)
      } catch {
        if ticket == generation { await fail(error as? VoiceError ?? .noInputDevice) }
      }
    }
  }

  public func speak(_ text: String) async {
    guard settings.current.spokenReplies, !text.isEmpty else { return }
    reply += 1
    let id = reply
    if !speaking { feed.send(.speaking(true)) }
    speaking = true
    filter.begin(text)
    await speaker.speak(text)
    if id == reply {
      speaking = false
      filter.end(at: .now())
      feed.send(.speaking(false))
    }
  }

  public func stopSpeaking() async {
    reply += 1
    guard speaking else { return }
    speaking = false
    filter.end(at: .now())
    feed.send(.speaking(false))
    await speaker.stop()
  }

  deinit {
    capture?.cancel()
    recognition?.cancel()
    warming?.cancel()
    if requested { Task { [source] in await source.stop() } }
    if speaking { Task { [speaker] in await speaker.stop() } }
    feed.finish()
  }
}
