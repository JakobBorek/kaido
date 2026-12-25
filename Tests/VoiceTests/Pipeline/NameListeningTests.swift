import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Voice

/// Reads the same words into every sound, and notes what the app itself gets to hear.
private struct ReadingEngine: SpeechEngine, WordReading {
  let info = SpeechEngineInfo(kind: .parakeet, displayName: "Test", downloadMegabytes: 0)
  let text: String
  let heard = Locked<[AudioChunk]>([])
  var isInstalled: Bool { true }
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }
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
