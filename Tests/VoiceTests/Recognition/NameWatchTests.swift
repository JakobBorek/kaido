import Foundation
import Synchronization
import Testing
import WingsuitCore

@testable import Voice

@Suite(.timeLimit(.minutes(1))) struct NameWatchTests {
  /// Quiet for a second, then a voice.
  private func sound(_ voice: [Float]) -> [AudioChunk] {
    let samples =
      [Float](repeating: 0.0002, count: 16_000) + voice + [Float](repeating: 0.0002, count: 16_000)
    let start = MonotonicTime.now()
    return stride(from: 0, to: samples.count, by: 320).map { offset in
      AudioChunk(
        samples: Array(samples[offset..<min(offset + 320, samples.count)]),
        startedAt: start + .seconds(Double(offset) / 16_000))
    }
  }
  private let tone = (0..<32_000).map { Float(0.2 * sin(Double($0) * 0.08)) }

  private func watch(_ text: String) async -> (calls: Int, reads: Int, handed: Double) {
    let (stream, input) = AsyncStream<AudioChunk>.makeStream()
    let calls = Mutex(0)
    let reads = Mutex(0)
    let watch = NameWatch()
    await withCheckedContinuation { (over: CheckedContinuation<Void, Never>) in
      watch.start(
        stream,
        read: { _ in
          reads.withLock { $0 += 1 }
          return text
        }, called: { calls.withLock { $0 += 1 } }, ended: { over.resume() })
      for chunk in sound(tone) { input.yield(chunk) }
      input.finish()
    }
    let handed = watch.handOver()
    watch.stop()
    var seconds = 0.0
    for await chunk in handed { seconds += Double(chunk.samples.count) / 16_000 }
    return (calls.withLock { $0 }, reads.withLock { $0 }, seconds)
  }

  @Test func theNameOpensItOnceAndTheSentenceIsKept() async {
    let result = await watch("Hey Kaido, what time is it?")
    #expect(result.calls == 1 && result.reads == 1)
    #expect(result.handed > 2.9 && result.handed < 3.6, "from just before the first word on")
  }

  @Test func otherTalkIsLookedAtTwiceAndForgotten() async {
    let result = await watch("We should go to the shop later")
    #expect(result.calls == 0 && result.reads == 2)
    #expect(result.handed == 0, "the shortcut opens it for what comes now")
  }

  /// With a real recording and the real recognizer: `KAIDO_SOUND=…/hey.wav`.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["KAIDO_SOUND"] != nil))
  func hearsItInARecording() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["KAIDO_SOUND"])
    let engine = ParakeetEngine(
      folder: URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3"))
    try await engine.prepareInstalled()
    let (stream, input) = AsyncStream<AudioChunk>.makeStream()
    let watch = NameWatch()
    let calls = Mutex(0)
    let clock = ContinuousClock()
    await withCheckedContinuation { (over: CheckedContinuation<Void, Never>) in
      watch.start(
        stream,
        read: { samples in
          let start = clock.now
          let text = await engine.words(in: samples)
          print(
            "READ \(Double(samples.count) / 16_000) s in \((clock.now - start).milliseconds) ms: \(text ?? "nothing")"
          )
          return text
        }, called: { calls.withLock { $0 += 1 } }, ended: { over.resume() })
      for chunk in sound((try? SoundFileTests.samples(URL(filePath: path))) ?? []) {
        input.yield(chunk)
      }
      input.finish()
    }
    watch.stop()
    print("CALLED \(calls.withLock { $0 }) times")
    #expect(calls.withLock { $0 } == (path.contains("hey") ? 1 : 0))
  }
}
