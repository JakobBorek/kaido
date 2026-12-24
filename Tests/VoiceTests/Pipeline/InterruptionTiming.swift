import Foundation
import Testing
import WingsuitCore
import WingsuitMocks
@testable import Voice

// One at a time with the other measurements: two recognizers at once slow each other down.
extension SpeechBenchmark {
  /// AEC is upstream of the tap. This deliberately injects even a full-volume copy
  /// downstream of it, then a different near-end instruction on the next run.
  @Test func interruptionTiming() async throws {
    let engine = ParakeetEngine()
    guard await engine.isInstalled else {
      print("Voice benchmark interruption needs the installed offline recognizer")
      return
    }
    try await engine.prepareInstalled()
    let message = "Open the calendar and show me next week"
    let command = "Cancel the search"
    let settings = InMemorySettingsStore()
    settings.update { $0.spokenReplies = true }
    for echo in [false, true] {
      let clip = try GeneratedSpeech.samples(
        echo ? message : command, voice: "Samantha", speed: 165)
      let speaker = HoldingSpeaker()
      let start = MonotonicTime.now() + .milliseconds(150)
      let source = GeneratedSpeech(
        samples: clip + Array(repeating: 0, count: 16000), startTime: start)
      let voice = VoiceController(
        settings: settings, source: source, parakeet: engine, synthesizer: speaker)
      let stream = voice.events()
      let reply = Task { await voice.speak(message) }
      for await _ in speaker.ready.stream { break }
      try await voice.startListening()
      var updates = [TranscriptUpdate]()
      var interruptions = 0
      var started = false
      for await event in stream {
        switch event {
        case .speechStarted: started = true
        case .transcript(let update): updates.append(update)
        case .bargeIn: interruptions += 1
        default: break
        }
        if event == .listening(false) { break }
      }
      let interrupted = await speaker.stoppedAt
      await voice.stopSpeaking()
      await reply.value
      #expect(started)
      if echo {
        print("Voice benchmark echo transcripts=\(updates.count)")
        #expect(updates.count == 0)
      } else {
        #expect(interruptions == 1)
        let stopped = try #require(interrupted)
        let latency = stopped.milliseconds(since: start)
        print("Voice benchmark interruption ms=\(latency)")
        #expect(latency >= 0 && latency < 100)
        let text = updates.last?.text.lowercased().split { !$0.isLetter }
        #expect(text == command.lowercased().split { !$0.isLetter })
      }
    }
    await engine.unload()
  }
}
