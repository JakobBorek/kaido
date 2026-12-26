import Foundation
import Testing
import WingsuitCore
import WingsuitMocks
@testable import Voice

actor Feed: AudioSource {
  var sink: AsyncStream<AudioChunk>.Continuation?
  var starts = 0
  var stops = 0
  var denied = false
  func deny() { denied = true }
  func start() throws -> AsyncStream<AudioChunk> {
    guard !denied else { throw VoiceError.microphoneDenied }
    starts += 1
    let pair = AsyncStream<AudioChunk>.makeStream()
    sink = pair.continuation
    return pair.stream
  }
  func stop() {
    sink?.finish()
    sink = nil
    stops += 1
  }
}

struct ListeningEngine: SpeechEngine {
  let info = SpeechEngineInfo(kind: .system, displayName: "Test", downloadMegabytes: 0)
  var isInstalled: Bool { true }
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }
  func unload() async {}
  func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error> {
    recognitionStream { output in
      for await frame in audio {
        output.yield(.speechStarted(at: frame.startedAt))
      }
    }
  }
}

@Suite struct ControllerTests {
  @Test func eventsAndFallback() async throws {
    let source = Feed()
    let messages = Locked<[String]>([])
    let controller = VoiceController(
      settings: InMemorySettingsStore(), source: source, parakeet: nil,
      system: ListeningEngine(), synthesizer: MockSpeechSynthesizer(),
      notice: { text in messages.update { $0.append(text) } })
    var iterator = controller.events().makeAsyncIterator()
    try await controller.prepare()
    try await controller.startListening()
    try await controller.startListening()
    #expect(await iterator.next() == .listening(true))
    await controller.setMuted(true)
    await controller.setMuted(true)
    #expect(await iterator.next() == .muted(true))
    #expect(await source.sink == nil)
    #expect(controller.isListening && controller.isMuted)
    await controller.setMuted(false)
    #expect(await iterator.next() == .muted(false))
    #expect(await source.starts == 2)
    await controller.stopListening()
    #expect(await iterator.next() == .listening(false))
    #expect(messages.value.count == 1)
    #expect(!controller.isListening)
    await source.deny()
    await #expect(throws: VoiceError.microphoneDenied) { try await controller.startListening() }
    #expect(await iterator.next() == .failed(.microphoneDenied))
  }

  @Test func stableWords() {
    var words = SystemWords()
    words.receive("Open", confirmed: true)
    words.receive(" saf", confirmed: false)
    #expect(words.stable == "Open")
    words.receive("Safari", confirmed: true)
    #expect(words.text == "Open Safari")
    #expect(words.draft.isEmpty)
  }

  @Test func aForcedEndIsNeitherStableNorTheEndOfTheSentence() {
    var words = SystemWords(after: "First")
    words.receive("Open the calendar and.", confirmed: false)
    words.end()
    // What the system really does when it has to finish at a pause.
    words.receive("Open the calendar, Anne.", confirmed: true)
    #expect(words.stable == "First" && words.trailsOff)
    #expect(words.text == "First Open the calendar, Anne.")
    words.settle()
    #expect(words.stable == "First Open the calendar, Anne." && !words.trailsOff)
  }

  @Test func aLaggingGuessDoesNotDelayTheEnd() {
    var words = SystemWords()
    words.receive("Scroll down to the", confirmed: false)
    words.end()
    words.receive("Scroll down to the bottom.", confirmed: true)
    #expect(!words.trailsOff)
    words = SystemWords()
    words.end()
    words.receive("Send it to", confirmed: true)
    #expect(words.trailsOff)
    words = SystemWords()
    words.end()
    words.receive("Send the report too.", confirmed: true)
    #expect(words.trailsOff)
  }

  @Test func thinkingPausesAreShortenedAndSpeechIsKept() {
    let start = MonotonicTime.now()
    let frames = (0..<40).map { index in
      AudioChunk(
        samples: .init(repeating: Float(index), count: 320),
        startedAt: start + .milliseconds(index * 20))
    }
    let kept = frames.shorteningPause(after: start + .milliseconds(200)).map { Int($0.samples[0]) }
    #expect(kept == Array(0..<11) + Array(37..<40))
    let short = frames.shorteningPause(after: start + .milliseconds(720))
    #expect(short.count == frames.count)
  }

  @Test func whoeverDictatesMayThinkLonger() {
    let now = MonotonicTime.now()
    var endpoint = Endpoint()
    endpoint.feed(.init(samples: .init(repeating: 0.1, count: 3200), startedAt: now))
    let end = now + .milliseconds(200)
    func waits(_ text: String, _ milliseconds: Int) -> Bool {
      !endpoint.isComplete(at: end + .milliseconds(milliseconds), text: text, isDictating: true)
    }
    for text in ["Thank you for the dinner.", "Stop.", "Did you see that?"] {
      #expect(waits(text, 1900) && !waits(text, 2000), "\(text)")
    }
    #expect(!waits("See you. Kaido, stop dictating.", 450), "that counts at once")
    #expect(!waits("See you. Click send.", 250), "and that even sooner")
  }

  @Test func peopleMayThink() {
    let now = MonotonicTime.now()
    var endpoint = Endpoint()
    endpoint.feed(.init(samples: .init(repeating: 0.1, count: 3200), startedAt: now))
    let end = now + .milliseconds(200)
    func waits(_ text: String, _ milliseconds: Int) -> Bool {
      !endpoint.isComplete(at: end + .milliseconds(milliseconds), text: text)
    }
    for text in ["open the calendar app", "zeig mir den Kalender"] {
      #expect(waits(text, 1100) && !waits(text, 1200), "\(text)")
    }
    // Hardly anything said yet.
    #expect(waits("Okay", 1400) && waits("the mail", 1400) && !waits("the mail", 1500))
    for text in [
      "Open the settings and", "write", "Send this to my", "öffne die", "show me, um", "e depois",
    ] {
      #expect(waits(text, 2400) && !waits(text, 2500), "\(text)")
    }
    for text in ["Stop!", "stop stop", "Cancel."] {
      #expect(waits(text, 300) && !waits(text, 350), "\(text)")
    }
    for text in ["Quit Kaido", "Quit Kaido.", "Kaido, quit yourself"] {
      #expect(waits(text, 250) && !waits(text, 300), "\(text)")
    }
    #expect(waits("Click send.", 200) && !waits("Click send", 250))
    #expect(waits("Stop the music", 1100), "that's a sentence")
    // The recognizer hears that the sentence is over.
    #expect(waits("Send the report to Anna.", 800) && !waits("Send the report to Anna.", 850))
    #expect(waits("How are you?", 600) && !waits("How are you?", 650))
    #expect(waits("Send the report to.", 2400), "not with that last word")
    #expect(waits("Click save.", 650) && !waits("Click save.", 700))
    #expect(waits("Okay.", 1400) && waits("Hey Kaido.", 340), "more is to come")
    #expect(Endpoint.isLikelyOver("Write to Anna that I'm late."))
    for text in ["Write to Anna", "Send it to.", "Okay.", "Click send."] {
      #expect(!Endpoint.isLikelyOver(text), "\(text)")
    }
  }
}
