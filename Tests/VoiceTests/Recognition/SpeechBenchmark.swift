import AVFoundation
import Darwin
import Foundation
import Testing
import WingsuitCore
@testable import Voice

struct GeneratedSpeech: AudioSource {
  let samples: [Float]
  let startTime: MonotonicTime

  // Only test sentences go through say -o. Delete the generated fixture before starting
  // recognition. No captured audio or output of a recognizer is ever persisted.
  static func samples(_ phrase: String, voice: String, speed: Int) throws -> [Float] {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
    defer { try? FileManager.default.removeItem(at: url) }
    let generator = Process()
    generator.executableURL = URL(filePath: "/usr/bin/say")
    generator.arguments = [
      "-o", url.path, "-v", voice, "-r", String(speed),
      "--data-format=LEF32@16000", phrase,
    ]
    try generator.run()
    // The system's voice service hangs now and then, and the measurement holds everyone's builds.
    let limit = DispatchWorkItem { generator.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: limit)
    generator.waitUntilExit()
    limit.cancel()
    try #require(generator.terminationStatus == 0)
    let file = try AVAudioFile(forReading: url)
    try #require(file.processingFormat.sampleRate == 16000)
    let pcm = try #require(
      AVAudioPCMBuffer(
        pcmFormat: file.processingFormat,
        frameCapacity: UInt32(file.length)))
    try file.read(into: pcm)
    let floats = try #require(pcm.floatChannelData?[0])
    let data = Array(UnsafeBufferPointer(start: floats, count: Int(pcm.frameLength)))
    let first = try #require(data.firstIndex { abs($0) > 0.003 })
    let last = try #require(data.lastIndex { abs($0) > 0.003 })
    return Array(data[first...last])
  }

  func start() async throws -> AsyncStream<AudioChunk> {
    AsyncStream { output in
      let job = Task {
        for offset in stride(from: 0, to: samples.count, by: 320) {
          let frame = AudioChunk(
            samples: Array(samples[offset..<min(offset + 320, samples.count)]),
            startedAt: startTime + .seconds(Double(offset) / 16000))
          let delay = frame.end - .now()
          if delay > .zero { try? await Task.sleep(for: delay) }
          if Task.isCancelled { break }
          output.yield(frame)
        }
        output.finish()
      }
      output.onTermination = { _ in job.cancel() }
    }
  }

  func stop() async {}
}

private func residentMB() -> Int {
  var info = mach_task_basic_info()
  var count = mach_msg_type_number_t(
    MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
  let result = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
      task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
    }
  }
  return result == KERN_SUCCESS ? Int(info.resident_size) / 1_000_000 : -1
}

func wordErrors(_ expected: [Substring], _ actual: [Substring]) -> Int {
  var row = Array(0...actual.count)
  for (i, ref) in expected.enumerated() {
    var next = [i + 1]
    for (j, word) in actual.enumerated() {
      next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (ref == word ? 0 : 1)))
    }
    row = next
  }
  return row[actual.count]
}

private func stats(_ samples: [Double]) -> String {
  guard let summary = LatencySummary(metric: .speechEndToFinal, samples: samples) else {
    return "none"
  }
  return String(format: "%.1f/%.1f", summary.p50, summary.p90)
}

func measureSpeech(_ engine: any SpeechEngine) async throws {
  let label = engine.info.displayName
  guard await engine.isInstalled else {
    print("Voice benchmark \(label) unavailable, no installed assets")
    return
  }
  let before = residentMB()
  if let local = engine as? ParakeetEngine {
    try await local.prepareInstalled()
  } else {
    try await engine.prepare { _ in }
  }
  if let system = engine as? SystemSpeechEngine {
    print("Voice benchmark system uses dictation=\(await system.usesDictation)")
  }
  var peak = max(before, residentMB())
  var delays = [Double]()
  var first = [Double]()
  var intervals = [Double]()
  var errors = 0
  var references = 0
  var falseEnds = 0
  var missed = 0
  var seed: UInt64 = 1234
  let phrases = [
    "Open the calendar and show me next week", "Scroll down to the bottom of the page",
    "Find the document and open a new window",
  ]
  for (voice, speed) in [("Samantha", 165), ("Karen", 205), ("Daniel", 135)] {
    for (index, phrase) in phrases.enumerated() {
      let clip = try GeneratedSpeech.samples(phrase, voice: voice, speed: speed)
      var samples = Array(repeating: Float(0), count: 3200) + clip
      let endIndex = samples.count
      samples += Array(repeating: 0, count: 32000)
      if index > 0 {
        for i in samples.indices {
          seed = seed &* 6364136223846793005 &+ 1
          samples[i] += Float(Int(seed >> 48) - 32768) / 32768 * Float(index) * 0.0007
        }
      }
      let start = MonotonicTime.now()
      let end = start + .seconds(Double(endIndex) / 16000)
      let source = GeneratedSpeech(samples: samples, startTime: start)
      var results: [TranscriptUpdate] = []
      var observations: [String] = []
      var previous: MonotonicTime?
      for try await event in engine.transcribe(try await source.start()) {
        guard case .transcript(let update) = event else { continue }
        let relative = Int(update.at.milliseconds(since: end))
        if relative >= -500 {
          let words = update.text.lowercased().split { !$0.isLetter }
          let edits = wordErrors(phrase.lowercased().split { !$0.isLetter }, words)
          observations.append("\(relative)ms=\(edits)err\(update.volatileText.isEmpty ? "s" : "v")")
        }
        peak = max(peak, residentMB())
        if update.isFinal {
          if update.at < end + .milliseconds(-50) { falseEnds += 1 }
          results.append(update)
        } else if !update.text.isEmpty, update.at < end {
          if let previous {
            intervals.append(update.at.milliseconds(since: previous))
          } else {
            first.append(update.at.milliseconds(since: start) - 200)
          }
          previous = update.at
        }
      }
      if let result = results.last, !result.text.isEmpty {
        // How late it is once the user had their time to think.
        let due = end + Endpoint.patience(after: result.text)
        delays.append(max(0, result.at.milliseconds(since: due)))
      } else {
        missed += 1
      }
      let expected = phrase.lowercased().split { !$0.isLetter }
      let actual = results.map(\.text).joined(separator: " ").lowercased().split { !$0.isLetter }
      errors += wordErrors(expected, actual)
      references += expected.count
      print("Voice benchmark tail \(observations.joined(separator: " "))")
      print(
        "Voice benchmark \(label) \(voice) \(index) finals=\(results.count) errors=\(wordErrors(expected,actual)) delay=\(results.last.map { Int($0.at.milliseconds(since:end)) } ?? -1)"
      )
      #expect(results.count == 1)
    }
  }
  await engine.unload()
  print(
    "Voice benchmark \(label) errors=\(errors)/\(references) first=\(stats(first)) n=\(first.count) cadence=\(stats(intervals)) final=\(stats(delays)) false=\(falseEnds) missed=\(missed) memoryMB=\(before)/\(peak)/\(residentMB())"
  )
  #expect(falseEnds == 0 && missed == 0)
  #expect(delays.sorted().dropFirst(delays.count / 2).first ?? .infinity <= 250)
}

@Suite(
  .serialized, .enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_TIMING_TESTS"] == "1"))
struct SpeechBenchmark {
  @Test func parakeetSpeech() async throws {
    try await measureSpeech(ParakeetEngine())
  }

  @Test func systemSpeech() async throws {
    try await measureSpeech(SystemSpeechEngine(locale: Locale(identifier: "en-US")))
  }

  /// The name isn't a word, and the recognizer writes what's closest. However it's heard, "quit Kaido" has to count, and soon.
  @Test func quittingIsHeard() async throws {
    let engine = ParakeetEngine()
    guard await engine.isInstalled else { return }
    try await engine.prepareInstalled()
    var missed: [String] = []
    var delays: [Double] = []
    // WINGSUIT_PART 0, 1 and 2 can run side by side.
    let part = ProcessInfo.processInfo.environment["WINGSUIT_PART"].flatMap(Int.init)
    let voices = [
      ("Samantha", 170), ("Karen", 200), ("Daniel", 160), ("Moira", 180), ("Rishi", 180),
      ("Anna", 180),
    ].enumerated().filter { part == nil || $0.offset % 3 == part }.map(\.element)
    for (voice, speed) in voices {
      for phrase in [
        "Quit Kaido", "Quit kydoe", "Quit kai doh", "Okay, quit kydoe please", "Close kydoe",
        "Kydoe, quit",
      ] {
        guard let clip = try? GeneratedSpeech.samples(phrase, voice: voice, speed: speed) else {
          continue
        }
        let samples =
          Array(repeating: Float(0), count: 3200) + clip + Array(repeating: 0, count: 20000)
        let start = MonotonicTime.now()
        let end = start + .seconds(Double(3200 + clip.count) / 16000)
        let source = GeneratedSpeech(samples: samples, startTime: start)
        var last: TranscriptUpdate?
        for try await event in engine.transcribe(try await source.start()) {
          if case .transcript(let update) = event, update.isFinal { last = last ?? update }
        }
        let heard = last?.text ?? ""
        let delay = last.map { $0.at.milliseconds(since: end) } ?? .infinity
        let isMeant = QuitWish.isMeant(by: heard)
        print(
          "Quitting \(voice): \"\(phrase)\" is \"\(heard)\" \(Int(min(delay, 9999))) ms \(isMeant ? "ok" : "MISSED")"
        )
        if isMeant { delays.append(delay) } else { missed.append(heard) }
      }
    }
    await engine.unload()
    #expect(missed.isEmpty, "\(missed)")
    #expect((delays.max() ?? .infinity) < 900)
  }

  /// A pause to think, in the middle of a sentence. It must not end the utterance, and the words
  /// must come out as well as without it. Then a second command on the same stream.
  @Test(
    arguments: [SpeechEngineKind.system, .parakeet],
    [
      (["Open the calendar and", "show me next week"], 1800),
      (["Send the report to", "the printer"], 450),
      // Nothing in the words announces that more is coming.
      (["Show me the calendar", "for next week"], 900),
    ])
  func pausedSpeech(kind: SpeechEngineKind, sentence: (parts: [String], pauseMS: Int)) async throws
  {
    let engine: any SpeechEngine
    if kind == .system {
      let system = SystemSpeechEngine(locale: Locale(identifier: "en-US"))
      try await system.prepare { _ in }
      engine = system
    } else {
      let local = ParakeetEngine()
      try await local.prepareInstalled()
      engine = local
    }
    let clips = try sentence.parts.map {
      try GeneratedSpeech.samples($0, voice: "Samantha", speed: 165)
    }
    let second = "Cancel the search"
    let whole = Self.words(sentence.parts.joined(separator: " "))

    // The recognizers mishear a synthetic word now and then. That isn't the pause's fault.
    let fluent = try await listen(to: [clips.flatMap { $0 }], pauses: [2000], with: engine)
    let paused = try await listen(
      to: clips + [GeneratedSpeech.samples(second, voice: "Samantha", speed: 165)],
      pauses: [sentence.pauseMS, 1800, 2000], with: engine)
    await engine.unload()

    print(
      "Pause test \(kind) \(sentence.pauseMS) ms, fluent \(fluent.finals.map(\.text)), paused \(paused.finals.map(\.text))"
    )
    try #require(fluent.finals.count == 1 && paused.finals.count == 2)
    // The system's recognizer hears "and" before a pause as "Anne" now and then, differently from run
    // to run. The user accepted that for the fallback. Parakeet has to be exact.
    #expect(
      wordErrors(whole, Self.words(paused.finals[0].text))
        <= wordErrors(whole, Self.words(fluent.finals[0].text)) + (kind == .system ? 1 : 0))
    #expect(Self.words(paused.finals[0].text).count == whole.count, "no word lost or doubled")
    #expect(Self.words(paused.finals[1].text) == Self.words(second))
    for (final, end) in zip(paused.finals, paused.ends.dropFirst()) { #expect(final.at >= end) }
  }

  private static func words(_ text: String) -> [Substring] {
    text.lowercased().split { !$0.isLetter }
  }

  /// Plays the clips in real time, each followed by its pause, and checks the order of events.
  private func listen(
    to clips: [[Float]], pauses: [Int], with engine: any SpeechEngine
  ) async throws -> (finals: [TranscriptUpdate], ends: [MonotonicTime]) {
    var samples = [Float](repeating: 0, count: 3200)
    var lengths: [Int] = []
    for (clip, pause) in zip(clips, pauses) {
      samples += clip
      lengths.append(samples.count)
      samples += Array(repeating: 0, count: pause * 16)
    }
    let start = MonotonicTime.now()
    let input = GeneratedSpeech(samples: samples, startTime: start)
    var started = 0
    var finished: [MonotonicTime] = []
    var finals: [TranscriptUpdate] = []
    var stable = ""
    for try await event in engine.transcribe(try await input.start()) {
      switch event {
      case .stopOverheard: break
      case .speechStarted:
        started += 1
        stable = ""
      case .speechEnded(let time): finished.append(time)
      case .transcript(let update):
        #expect(update.utterance == started)
        #expect(update.stableText.hasPrefix(stable))
        stable = update.stableText
        if update.isFinal {
          #expect(update.speechEndedAt == finished.last)
          finals.append(update)
        }
      }
    }
    #expect(started == finals.count && finished.count == finals.count)
    return (finals, lengths.map { start + .seconds(Double($0) / AudioChunk.sampleRate) })
  }
}
