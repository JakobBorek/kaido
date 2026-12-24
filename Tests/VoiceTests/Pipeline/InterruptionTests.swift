import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks
@testable import Voice

actor HoldingSpeaker: SpeechSynthesizing {
  let ready = AsyncStream<Void>.makeStream()
  private var finish: CheckedContinuation<Void, Never>?
  private nonisolated let active = Mutex(false)
  nonisolated var isSpeaking: Bool { active.withLock { $0 } }
  var stoppedAt: MonotonicTime?
  func speak(_ text: String) async {
    active.withLock { $0 = true }
    await withCheckedContinuation { wait in
      finish = wait
      ready.continuation.yield(())
    }
  }
  func stop() async {
    stoppedAt = .now()
    active.withLock { $0 = false }
    finish?.resume()
    finish = nil
  }
}

struct RepeatingEngine: SpeechEngine {
  let info = SpeechEngineInfo(kind: .system, displayName: "Replay", downloadMegabytes: 0)
  let text: String
  let heard = Locked<[Float]>([])
  var isInstalled: Bool { true }
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }
  func unload() async {}
  func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error> {
    recognitionStream { output in
      for await frame in audio {
        heard.update { $0 += frame.samples }
        output.yield(.speechStarted(at: frame.startedAt))
        output.yield(
          .transcript(.init(utterance: 1, stableText: "", volatileText: String(text.prefix(3)))))
        output.yield(.speechEnded(at: frame.end))
        let final = TranscriptUpdate(
          utterance: 1, stableText: text, isFinal: true, speechEndedAt: frame.end)
        output.yield(.transcript(final))
        output.yield(.transcript(final))
      }
    }
  }
}

@Suite(.timeLimit(.minutes(1))) struct InterruptionTests {
  @Test(arguments: [true, false])
  func replyDoesNotBecomeACommand(echo: Bool) async throws {
    let source = Feed()
    let speaker = HoldingSpeaker()
    let store = InMemorySettingsStore()
    store.update {
      $0.speechEngine = .system; $0.spokenReplies = true
    }
    let engine = RepeatingEngine(text: echo ? "Open the window." : "Cancel the search.")
    let controller = VoiceController(
      settings: store, source: source, system: engine, synthesizer: speaker)
    let stream = controller.events()
    try await controller.startListening()
    let reply = Task { await controller.speak("Open the window") }
    for await _ in speaker.ready.stream { break }
    let samples = [Float](repeating: 0.1, count: 640)
    let sink = try #require(await source.sink)
    sink.yield(.init(samples: samples, startedAt: .now()))
    sink.finish()
    var events = [VoiceEvent]()
    var updates = [TranscriptUpdate]()
    for await event in stream {
      events.append(event)
      if case .transcript(let update) = event { updates.append(update) }
      if event == .listening(false) { break }
    }
    await reply.value
    #expect(engine.heard.value == samples)
    #expect(events.filter { $0 == .bargeIn }.count == 1)
    #expect(events.filter { $0 == .speaking(false) }.count == 1)
    #expect(!speaker.isSpeaking)
    if echo {
      #expect(updates.isEmpty)
    } else {
      #expect(updates.filter(\.isFinal).count == 1)
      #expect(updates.last?.text == "Cancel the search.")
    }
  }

  @Test func spokenRepliesRequireOptIn() async {
    let speaker = MockSpeechSynthesizer()
    let settings = InMemorySettingsStore()
    let voice = VoiceController(settings: settings, synthesizer: speaker)
    await voice.speak("Good morning.")
    #expect(speaker.spoken.value.isEmpty)
    settings.update { $0.spokenReplies = true }
    await voice.speak("Good morning.")
    #expect(speaker.spoken.value == ["Good morning."])
  }

  @Test func naturalSpeech() {
    let plain = SpokenText.sentences(
      "# Results\n- **Read** [this guide](https://example.org).\nNext step. See you soon.")
    #expect(plain == ["Results", "Read this guide.", "Next step.", "See you soon."])
    let long = SpokenText.sentences(String(repeating: "word ", count: 400))
    #expect(long.allSatisfy { $0.count <= 240 })
    #expect(long.joined(separator: " ").split(separator: " ").count == 400)
    #expect(!SpokenText.sentences("Öffne das Fenster.").isEmpty)
  }

  @Test func echoExpiresAfterPlayback() {
    var filter = ReplyFilter()
    let now = MonotonicTime.now()
    filter.begin("Please OPEN the Calendar")
    filter.end(at: now)
    filter.speechStarted(at: now + .milliseconds(90))
    let update = TranscriptUpdate(utterance: 1, stableText: "open the calendar", isFinal: true)
    let during = filter.allows(update)
    #expect(!during)
    filter.speechStarted(at: now + .seconds(1))
    let later = filter.allows(update)
    #expect(later)
  }

  @Test func echoAcrossMarkdownLinkIsSuppressed() {
    var filter = ReplyFilter()
    filter.begin("Please [open the calendar](https://example.org) and show next week.")
    filter.speechStarted(at: .now())
    let update = TranscriptUpdate(
      utterance: 1, stableText: "Open the calendar and show next week", isFinal: true)
    let leaked = filter.allows(update)
    #expect(!leaked)
  }
}
