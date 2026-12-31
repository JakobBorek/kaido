import Foundation
import Testing
import WingsuitCore
import WingsuitMocks
@testable import Voice

struct FailureEngine: SpeechEngine {
  let info = SpeechEngineInfo(kind: .parakeet, displayName: "Test", downloadMegabytes: 0)
  let failAtStart: Bool
  var isInstalled: Bool { true }
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
    if failAtStart { throw VoiceError.modelNotInstalled }
    progress(1)
  }
  func unload() async {}
  func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error> {
    AsyncThrowingStream { $0.finish(throwing: VoiceError.engineFailed("Recognition stopped.")) }
  }
}

@Suite(.timeLimit(.minutes(1))) struct SessionTests {
  @Test(arguments: [false, true])
  func fallbackStaysInVoiceMode(startup: Bool) async throws {
    let source = Feed()
    let fallback = MockSpeechEngine(script: [
      .transcript(
        .init(
          utterance: 1,
          stableText: "New tab", isFinal: true, speechEndedAt: .now()))
    ])
    let notices = Locked<[String]>([])
    let voice = VoiceController(
      settings: InMemorySettingsStore(), source: source,
      parakeet: FailureEngine(failAtStart: startup), system: fallback,
      synthesizer: MockSpeechSynthesizer(),
      notice: { message in notices.update { $0.append(message) } })
    let stream = voice.events()
    try await voice.startListening()
    var utterances = [String]()
    var listening = [Bool]()
    for await event in stream {
      if case .failed = event { Issue.record("Fallback should leave listening on") }
      if case .listening(let value) = event { listening.append(value) }
      if case .transcript(let update) = event { utterances.append(update.text) }
      if event == .listening(false) { break }
    }
    #expect(listening == [true, false])
    let message = try #require(notices.value.first)
    #expect(notices.value.count == 1)
    #expect(message.contains("Using system speech"))
    #expect(message.contains("repeat") == !startup)
    #expect(utterances == ["New tab"])
    #expect(await source.starts == (startup ? 1 : 2))
  }

  @Test func missingFallbackProducesOnlyTerminalError() async throws {
    let notices = Locked(0)
    let source = Feed()
    let voice = VoiceController(
      settings: InMemorySettingsStore(), source: source, parakeet: nil,
      system: FailureEngine(failAtStart: true), synthesizer: MockSpeechSynthesizer(),
      notice: { _ in notices.update { $0 += 1 } })
    var events = voice.events().makeAsyncIterator()
    await #expect(throws: VoiceError.modelNotInstalled) { try await voice.startListening() }
    #expect(await events.next() == .failed(.modelNotInstalled))
    #expect(!voice.isListening)
    // It opens first, because loading a recognizer takes its time, and it's closed again.
    #expect(await source.starts == 1)
    #expect(await source.sink == nil)
    #expect(notices.value == 0)
  }

  @Test func anOpenCardTurnsWhatSoundsLikeApproveIntoIt() async throws {
    let settings = InMemorySettingsStore()
    settings.update { $0.speechEngine = .system }
    for isDeciding in [true, false] {
      let voice = VoiceController(
        settings: settings, source: Feed(),
        system: MockSpeechEngine(
          script: [
            .transcript(TranscriptUpdate(utterance: 1, stableText: "It", volatileText: "prove")),
            .transcript(TranscriptUpdate(utterance: 1, stableText: "It prove.", isFinal: true)),
          ], interval: .milliseconds(20)), synthesizer: MockSpeechSynthesizer())
      await voice.expect(SpokenContext(isDeciding: isDeciding, names: ["Marko"]))
      let events = voice.events()
      try await voice.startListening()
      var shown: [String] = []
      for await event in events {
        guard case .transcript(let update) = event else { continue }
        shown.append(update.text)
        if update.isFinal { break }
      }
      // The box never shows the wrong word either.
      #expect(shown == (isDeciding ? ["Approve", "Approve."] : ["It prove", "It prove."]))
      await voice.stopListening()
    }
  }

  @Test func thousandLifecycleRaces() async throws {
    let source = Feed()
    let settings = InMemorySettingsStore()
    settings.update { $0.speechEngine = .system }
    let voice = VoiceController(
      settings: settings, source: source,
      system: ListeningEngine(), synthesizer: MockSpeechSynthesizer())
    let stream = voice.events()
    var seed: UInt64 = 9986
    for _ in 0..<1000 {
      await withTaskGroup(of: Void.self) { group in
        for _ in 0..<8 {
          seed = seed &* 6364136223846793005 &+ 1
          let action = seed >> 62
          group.addTask {
            switch action {
            case 0: try? await voice.startListening()
            case 1: await voice.stopListening()
            default: await voice.setMuted(action == 2)
            }
          }
        }
      }
      await voice.stopListening()
      #expect(!voice.isListening)
      #expect(await source.sink == nil)
    }
    await voice.setMuted(false)
    try await voice.startListening()
    let sink = try #require(await source.sink)
    let last = MonotonicTime.now()
    sink.yield(.init(samples: [0.1], startedAt: last))
    var listening = false
    var muted = false
    for await event in stream {
      switch event {
      case .listening(let value):
        #expect(value != listening)
        listening = value
      case .muted(let value):
        #expect(value != muted)
        muted = value
      case .failed: Issue.record("Unexpected lifecycle failure")
      default: break
      }
      if event == .speechStarted(at: last) { break }
    }
    #expect(listening && !muted)
    await voice.stopListening()
  }

  @Test func staleInputCannotCrossMute() async throws {
    let source = Feed()
    let settings = InMemorySettingsStore()
    settings.update { $0.speechEngine = .system }
    let voice = VoiceController(
      settings: settings, source: source,
      system: ListeningEngine(), synthesizer: MockSpeechSynthesizer())
    var iterator = voice.events().makeAsyncIterator()
    try await voice.startListening()
    let old = try #require(await source.sink)
    await voice.setMuted(true)
    await voice.setMuted(false)
    old.yield(.init(samples: [0.1], startedAt: .init(nanoseconds: 300)))
    let new = try #require(await source.sink)
    let time = MonotonicTime.now()
    new.yield(.init(samples: [0.2], startedAt: time))
    #expect(await iterator.next() == .listening(true))
    #expect(await iterator.next() == .muted(true))
    #expect(await iterator.next() == .muted(false))
    #expect(await iterator.next() == .speechStarted(at: time))
    await voice.stopListening()
  }
}
