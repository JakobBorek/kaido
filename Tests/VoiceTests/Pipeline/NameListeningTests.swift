import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Voice

/// Reads the same words into every sound, and notes what the app itself gets to hear.
private struct ReadingEngine: SpeechEngine, WordReading {
  let info = SpeechEngineInfo(kind: .parakeet, displayName: "Test", downloadMegabytes: 0)
  let text: String
  var loading = Duration.zero
  let heard = Locked<[AudioChunk]>([])
  var isInstalled: Bool { true }
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
    try await Task.sleep(for: loading)
    progress(1)
  }
  func unload() async {}
  func words(in samples: [Float]) async -> String? { text }
  func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error> {
    recognitionStream { _ in for await chunk in audio { heard.update { $0.append(chunk) } } }
  }
}

/// A microphone that takes its time.
private actor SlowFeed: AudioSource {
  var isStarting = false
  var isOn = false
  private var gate: CheckedContinuation<Void, Never>?
  private var sink: AsyncStream<AudioChunk>.Continuation?
  func open() { gate?.resume() }
  func start() async throws -> AsyncStream<AudioChunk> {
    await withCheckedContinuation { gate in
      self.gate = gate
      isStarting = true
    }
    isOn = true
    let (stream, sink) = AsyncStream<AudioChunk>.makeStream()
    self.sink = sink
    return stream
  }
  func stop() { isOn = false }
}

@Suite(.timeLimit(.minutes(1))) struct NameListeningTests {
  private func controller(_ source: any AudioSource, _ engine: ReadingEngine) -> VoiceController {
    VoiceController(
      settings: InMemorySettingsStore(), source: source, parakeet: engine,
      synthesizer: MockSpeechSynthesizer(), notice: { _ in })
  }

  @Test func calledItListensOverTheSameMicrophone() async throws {
    let source = Feed()
    let engine = ReadingEngine(text: "Hey Kaido, what time is it?")
    let voice = controller(source, engine)
    var events = voice.events().makeAsyncIterator()
    await voice.listenForName(true)
    let sink = try #require(await source.sink)
    let begin = MonotonicTime.now()
    for number in 0..<100 {
      sink.yield(
        AudioChunk(
          samples: (0..<320).map { number < 30 ? 0.0002 : Float(0.2 * sin(Double($0) * 0.08)) },
          startedAt: begin + .milliseconds(20 * number)))
    }
    #expect(await events.next() == .called)
    try await voice.startListening()
    while engine.heard.value.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
    #expect(await source.starts == 1)
    await voice.stopListening()
  }

  /// The window and the recognizer take their time. Whoever has pressed the shortcut is speaking already.
  @Test func whatIsSaidWithTheShortcutCounts() async throws {
    let source = Feed()
    let engine = ReadingEngine(text: "nothing", loading: .milliseconds(200))
    let voice = controller(source, engine)
    voice.willListen(since: .now())
    while await source.sink == nil { try await Task.sleep(for: .milliseconds(1)) }
    let sink = try #require(await source.sink)
    let begin = MonotonicTime.now()
    for number in 0..<10 {
      sink.yield(
        AudioChunk(
          samples: [Float](repeating: 0.1, count: 320),
          startedAt: begin + .milliseconds(20 * number)))
    }
    try await voice.startListening()
    while engine.heard.value.count < 10 { try await Task.sleep(for: .milliseconds(1)) }
    #expect(engine.heard.value.first?.startedAt == begin)
    #expect(await source.starts == 1, "the same microphone, not another one")
    await voice.stopListening()
  }

  /// "Hey Kaido" has the microphone open already. What was said before the key was pressed was for somebody else.
  @Test func nothingFromBeforeTheShortcut() async throws {
    let source = Feed()
    let engine = ReadingEngine(text: "nothing")
    let voice = controller(source, engine)
    await voice.listenForName(true)
    let sink = try #require(await source.sink)
    let begin = MonotonicTime.now()
    for number in 0..<50 {
      sink.yield(
        AudioChunk(
          samples: [Float](repeating: 0.0002, count: 320),
          startedAt: begin + .milliseconds(20 * number)))
    }
    try await Task.sleep(for: .milliseconds(50))
    // It was pressed after the thirtieth.
    voice.willListen(since: begin + .milliseconds(600))
    try await voice.startListening()
    while engine.heard.value.count < 20 { try await Task.sleep(for: .milliseconds(1)) }
    #expect(engine.heard.value.count == 20)
    #expect(engine.heard.value.first?.startedAt == begin + .milliseconds(600))
    await voice.stopListening()
  }

  @Test func aMicrophoneNobodyAsksForCloses() async throws {
    let source = Feed()
    let voice = VoiceController(
      settings: InMemorySettingsStore(), source: source, echo: nil,
      parakeet: ReadingEngine(text: ""), synthesizer: MockSpeechSynthesizer(),
      earlyLimit: .milliseconds(60), notice: { _ in })
    voice.willListen(since: .now())
    while await source.starts == 0 { try await Task.sleep(for: .milliseconds(1)) }
    while await source.stops == 0 { try await Task.sleep(for: .milliseconds(5)) }
    #expect(await source.sink == nil && !voice.isListening)
  }

  @Test func switchedOffWhileTheMicrophoneStartsItGoesOffAgain() async throws {
    let source = SlowFeed()
    let voice = controller(source, ReadingEngine(text: ""))
    let start = Task { await voice.listenForName(true) }
    while await !source.isStarting { try await Task.sleep(for: .milliseconds(1)) }
    await voice.listenForName(false)
    await source.open()
    await start.value
    #expect(await !source.isOn)
  }
}

/// On the phone in another app.
@Suite(.timeLimit(.minutes(1))) struct CallTests {
  /// The app knows their voice. On the phone that says nothing about whom they're talking to.
  private func update(_ utterance: Int, _ text: String, isFinal: Bool = true) -> SpeechEvent {
    var update = TranscriptUpdate(
      utterance: utterance, stableText: text, isFinal: isFinal, speechEndedAt: .now())
    update.speaker = .user
    return .transcript(update)
  }

  private func heard(isOnCall: Bool) async throws -> (texts: [String], calls: [Bool]) {
    let settings = InMemorySettingsStore()
    settings.update { $0.speechEngine = .system }
    let voice = VoiceController(
      settings: settings, source: Feed(), parakeet: nil,
      system: MockSpeechEngine(script: [
        update(1, "Hi Mum,", isFinal: false), update(1, "Hi Mum, how are you?"),
        update(2, "Hey Kaido, never mind,", isFinal: false),
        update(2, "Hey Kaido, never mind, don't call them."), update(3, "Yes, do it."),
      ]), synthesizer: MockSpeechSynthesizer(), isOnCall: { isOnCall }, notice: { _ in })
    let events = voice.events()
    try await voice.startListening()
    var (texts, calls): ([String], [Bool]) = ([], [])
    for await event in events {
      if case .transcript(let update) = event { texts.append(update.text) }
      if case .onCall(let isOn) = event { calls.append(isOn) }
      if event == .listening(false) { break }
    }
    return (texts, calls)
  }

  @Test func onlyWhatHasItsNameInItCounts() async throws {
    let result = try await heard(isOnCall: true)
    #expect(result.texts == ["Hey Kaido, never mind,", "Hey Kaido, never mind, don't call them."])
    #expect(result.calls == [true])
  }

  @Test func withoutACallEverythingDoes() async throws {
    let result = try await heard(isOnCall: false)
    #expect(result.texts.count == 5 && result.calls.isEmpty)
  }

  /// 26 dB quieter, and the rumble that macOS otherwise takes out is in it.
  @Test func theBareMicrophoneGetsItsVoiceBack() {
    func tone(_ frequency: Float, _ level: Float) -> [Float] {
      (0..<16_000).map { level * sin(2 * .pi * frequency * Float($0) / 16_000) }
    }
    func loudness(_ samples: [Float]) -> Float {
      let end = samples.suffix(8000)
      return (end.reduce(0) { $0 + $1 * $1 } / Float(end.count)).squareRoot()
    }
    let boost = Boost()
    let voice = tone(500, 0.005)
    #expect(boost.apply(to: voice) == voice)
    boost.set(isBare: true)
    #expect(abs(loudness(boost.apply(to: voice)) / loudness(voice) - 20) < 1)
    #expect(loudness(boost.apply(to: tone(50, 0.005))) < loudness(voice) * 0.6)
    #expect(boost.apply(to: tone(500, 0.5)).allSatisfy { abs($0) <= 1 })
    boost.set(isBare: false)
    #expect(boost.apply(to: voice) == voice)
  }
}
