import Foundation
import Testing
import WingsuitCore

@testable import Voice

/// What the real recognizer makes of names, before and after the user's vocabulary. Computer voices only, no
/// microphone. `WINGSUIT_VOICE_NAMES=1 scripts/test.sh --module Voice --filter NamesBenchmark`
@Suite(
  .serialized, .enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_VOICE_NAMES"] == "1"))
struct NamesBenchmark {
  @Test func names() async throws {
    // Tests have their own data folder; the model is in the real one.
    let models = URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3")
    let engine = ParakeetEngine(folder: models)
    guard await engine.isInstalled else { return print("Parakeet isn't installed") }
    try await engine.prepareInstalled()
    var settings = WingsuitSettings()
    settings.teach("Subway Surfers")
    let vocabulary = Vocabulary.ofUser(settings)
    var (raw, taught, count) = (0, 0, 0)
    let sentences = [
      "Hey Kaido, open Safari", "Kaido, stop", "Play Subway Surfers in full screen",
      "No, I said Kaido", "Learn the word Kaido", "Open the Kaido settings and approve it",
      "Send Anna a message that I'm running late",
    ]
    for voice in ["Samantha", "Daniel"] {
      for sentence in sentences {
        let clip = try GeneratedSpeech.samples(sentence, voice: voice, speed: 175)
        let samples =
          Array(repeating: Float(0), count: 3200) + clip + Array(repeating: 0, count: 28000)
        let source = GeneratedSpeech(samples: samples, startTime: .now())
        var heard = ""
        for try await event in engine.transcribe(try await source.start()) {
          if case .transcript(let update) = event, update.isFinal { heard += update.text }
        }
        func errors(_ text: String) -> Int {
          wordErrors(
            sentence.lowercased().split { !$0.isLetter }, text.lowercased().split { !$0.isLetter })
        }
        let better = vocabulary.corrected(heard)
        raw += errors(heard)
        taught += errors(better)
        count += sentence.split(separator: " ").count
        print("NAMES \(voice): \(sentence) | \(heard) | \(better)")
      }
    }
    await engine.unload()
    print("NAMES wrong words: \(raw) before, \(taught) with the vocabulary, of \(count)")
    #expect(taught <= raw)
  }

  /// What single words for an approval card and short commands turn into: clean, with the start cut off as
  /// when the microphone opens a moment late, and with noise. German voices stand for an accent.
  @Test func cards() async throws {
    let models = URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3")
    let engine = ParakeetEngine(folder: models)
    guard await engine.isInstalled else { return print("Parakeet isn't installed") }
    try await engine.prepareInstalled()
    let voices = [
      "Samantha", "Daniel", "Karen", "Moira", "Rishi", "Tessa", "Fred", "Ralph", "Anna",
      "Eddy (German (Germany))", "Sandy (German (Germany))", "Reed (German (Germany))",
    ]
    var generator = SystemRandomNumberGenerator()
    for phrase in ["Approve", "Cancel", "Click send", "Open the mail tab"] {
      var heard: [String: Int] = [:]
      for voice in voices {
        let clip = try GeneratedSpeech.samples(phrase, voice: voice, speed: 175)
        for (cut, noise) in [(0, Float(0)), (1000, 0), (1800, 0), (0, 0.012)] {
          let samples =
            (Array(repeating: Float(0), count: 3200) + clip.dropFirst(cut)
            + Array(repeating: 0, count: 28000)).map {
              $0 + (noise > 0 ? Float.random(in: -noise...noise, using: &generator) : 0)
            }
          // In the past, so nothing waits for real time.
          let start = MonotonicTime.now() + .seconds(-Double(samples.count) / 16000)
          let source = GeneratedSpeech(samples: samples, startTime: start)
          var text = ""
          for try await event in engine.transcribe(try await source.start()) {
            if case .transcript(let update) = event, update.isFinal { text += update.text }
          }
          heard[text, default: 0] += 1
        }
      }
      let list = heard.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        .map { "\($0.value)x “\($0.key)”" }
      print("CARDS \(phrase): \(list.joined(separator: ", "))")
    }
    await engine.unload()
  }

  /// Somebody else talks in the room, over the user's words or right after them, at different distances. How
  /// many of the user's words get lost and how many of the others' get in, with and without listening to the
  /// near voice only, and how long the sentence stays open. Computer voices.
  @Test func others() async throws {
    let models = URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3")
    let engine = ParakeetEngine(folder: models)
    guard await engine.isInstalled else { return print("Parakeet isn't installed") }
    try await engine.prepareInstalled()
    // With the voice model, each speaker has taught their voice, and the others are as close as they are.
    let model = ProcessInfo.processInfo.environment["WINGSUIT_VOICE_MODEL"]
    let own = model.map { OwnVoice(folder: URL(filePath: $0)) }
    try await own?.prepare()
    // Nobody has taught it anything: it compares with whoever was closest.
    let knowsNobody = ProcessInfo.processInfo.environment["WINGSUIT_VOICE_TAUGHT"] == "0"
    let learned = [
      "Hey Kaido, open my calendar and show me what is planned for next week.",
      "Scroll down to the bottom of the page and click on send.",
      "What is the weather going to be like tomorrow afternoon?",
    ]
    let talk = "And then she said we should all go to the lake on Sunday if the weather is nice"
    let sentences = [
      ("Samantha", "Write to Anna that I am running late for dinner", "Daniel"),
      ("Daniel", "Open the calendar and show me next week", "Karen"),
      ("Reed (English (US))", "Find the document and open a new window", "Samantha"),
      ("Karen", "Turn on the enabled checkbox", "Ralph"),
      ("Moira", "Please delete the second paragraph", "Fred"),
    ]
    func scaled(_ samples: [Float], to decibels: Float) throws -> [Float] {
      let level = try #require(NearVoice.reference(NearVoice.levels(of: samples)))
      let factor = pow(10, (decibels - level) / 20)
      return samples.map { $0 * factor }
    }
    let clips = try sentences.map { voice, sentence, other in
      (
        words: sentence.lowercased().split(separator: " ").map(String.init),
        near: try scaled(GeneratedSpeech.samples(sentence, voice: voice, speed: 175), to: -22),
        far: try scaled(GeneratedSpeech.samples(talk, voice: other, speed: 185), to: -22)
      )
    }
    var profiles: [[Float]] = []
    if let own {
      for (voice, _, _) in sentences {
        var prints: [[Float]] = []
        for text in learned {
          prints.append(
            try await own.print(of: GeneratedSpeech.samples(text, voice: voice, speed: 175)))
        }
        profiles.append(OwnVoice.mean(prints))
      }
    }
    for (distance, isOverlapping) in [
      (Float.infinity, false), (15, false), (6, false), (0, false), (6, true),
    ] {
      var (lost, added, ends) = ([0, 0], [0, 0], [[Double](), []])
      for (speaker, clip) in clips.enumerated() {
        var samples = [Float](repeating: 0, count: 3200) + clip.near
        let end = samples.count
        samples += [Float](repeating: 0, count: 80000)
        if distance.isFinite {
          let start = isOverlapping ? 9000 : end + 1600
          for index in clip.far.indices where start + index < samples.count {
            samples[start + index] += clip.far[index] * pow(10, -distance / 20)
          }
        }
        for index in samples.indices { samples[index] += Float.random(in: -0.0006...0.0006) }
        for (place, nearOnly) in [false, true].enumerated() {
          engine.hearsOnlyNearVoice = nearOnly
          engine.ownVoice = nearOnly ? own.map { ($0, knowsNobody ? nil : profiles[speaker]) } : nil
          // In the past, so nothing waits for real time.
          let start = MonotonicTime.now() + .seconds(-Double(samples.count) / 16000)
          var finals: [TranscriptUpdate] = []
          for try await event in engine.transcribe(
            try await GeneratedSpeech(samples: samples, startTime: start).start())
          {
            if case .transcript(let update) = event, update.isFinal { finals.append(update) }
          }
          let text = finals.map(\.text).joined(separator: " ")
          var heard = text.lowercased().split { !$0.isLetter }.map(String.init)
          for word in clip.words {
            if let index = heard.firstIndex(of: word) {
              heard.remove(at: index)
            } else {
              lost[place] += 1
            }
          }
          added[place] += heard.count
          if let last = finals.first?.speechEndedAt {
            ends[place].append(last.milliseconds(since: start) - Double(end) / 16)
          }
          if nearOnly { print("OTHERS \(distance) \(isOverlapping): \(text)") }
        }
      }
      func mean(_ list: [Double]) -> Int { Int(list.reduce(0, +) / Double(max(list.count, 1))) }
      let count = clips.reduce(0) { $0 + $1.words.count }
      print(
        "OTHERS TOTAL \(distance) dB quieter, \(isOverlapping ? "at the same time" : "afterwards"), of \(count) words: lost \(lost[0]) before, \(lost[1]) now; foreign \(added[0]) before, \(added[1]) now; sentence open \(mean(ends[0])) ms before, \(mean(ends[1])) ms now"
      )
    }
    await engine.unload()
  }

  /// How alike the same and different voices are, for pieces of different length, and how long that takes.
  /// `WINGSUIT_VOICE_MODEL` is the folder with the voice model.
  @Test func voices() async throws {
    guard let folder = ProcessInfo.processInfo.environment["WINGSUIT_VOICE_MODEL"] else { return }
    let own = OwnVoice(folder: URL(filePath: folder))
    try await own.prepare()
    let names = [
      "Samantha", "Daniel", "Karen", "Moira", "Rishi", "Tessa", "Fred", "Ralph", "Kathy", "Anna",
      "Eddy (German (Germany))", "Reed (English (UK))",
    ]
    let learned = [
      "Hey Kaido, open my calendar and show me next week.",
      "Please write to Anna that I am running ten minutes late.",
      "Scroll down to the bottom of the page and click send.",
      "What is the weather going to be like tomorrow afternoon?",
    ]
    let test =
      "Find the document from yesterday, open it in a new window and read the second paragraph to me please"
    var profiles: [[Float]] = []
    var clips: [[Float]] = []
    for name in names {
      var prints: [[Float]] = []
      for sentence in learned {
        prints.append(
          try await own.print(of: GeneratedSpeech.samples(sentence, voice: name, speed: 175)))
      }
      profiles.append(OwnVoice.mean(prints))
      clips.append(try GeneratedSpeech.samples(test, voice: name, speed: 185))
    }
    for seconds in [0.5, 0.8, 1.2, 1.6, 2.4] {
      let count = Int(seconds * 16000)
      var (same, other, times): ([Float], [Float], [Double]) = ([], [], [])
      for (speaker, clip) in clips.enumerated() {
        for start in stride(from: 0, to: clip.count - count, by: 8000) {
          let begin = MonotonicTime.now()
          let print = try await own.print(of: Array(clip[start..<(start + count)]))
          times.append(MonotonicTime.now().milliseconds(since: begin))
          for (index, profile) in profiles.enumerated() {
            let likeness = OwnVoice.likeness(print, profile)
            if index == speaker { same.append(likeness) } else { other.append(likeness) }
          }
        }
      }
      same.sort()
      other.sort()
      times.sort()
      func at(_ list: [Float], _ share: Double) -> String {
        String(format: "%.2f", list[Int(Double(list.count - 1) * share)])
      }
      print(
        "VOICES \(seconds) s: same lowest \(at(same, 0)), 5% \(at(same, 0.05)), middle \(at(same, 0.5)); other middle \(at(other, 0.5)), 95% \(at(other, 0.95)), highest \(at(other, 1)); \(same.count) and \(other.count) pieces; \(Int(times[times.count / 2])) ms"
      )
    }
  }

  /// When the model may start thinking and when the sentence counts as over, after the last sound.
  @Test func ends() async throws {
    let models = URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3")
    let engine = ParakeetEngine(folder: models)
    guard await engine.isInstalled else { return print("Parakeet isn't installed") }
    try await engine.prepareInstalled()
    for sentence in [
      "Click send", "Stop", "Open Safari", "How long is the flight to Rome?",
      "Write to Anna that I am running late", "Turn on the enabled checkbox",
    ] {
      let clip = try GeneratedSpeech.samples(sentence, voice: "Samantha", speed: 175)
      let samples =
        Array(repeating: Float(0), count: 3200) + clip + Array(repeating: 0, count: 40000)
      let start = MonotonicTime.now()
      let end = start + .seconds(Double(3200 + clip.count) / 16000)
      let source = GeneratedSpeech(samples: samples, startTime: start)
      var (thinks, over, text) = (-1, -1, "")
      for try await event in engine.transcribe(try await source.start()) {
        guard case .transcript(let update) = event else { continue }
        let time = Int(update.at.milliseconds(since: end))
        if update.isLikelyOver, thinks < 0 { thinks = time }
        if update.isFinal { (over, text) = (time, update.text) }
      }
      print("ENDS thinks after \(thinks) ms, over after \(over) ms: \(text)")
    }
    await engine.unload()
  }

  /// Every reading of a few longer sentences with its time: what the bar has to turn into calm, prompt text.
  @Test func readings() async throws {
    let models = URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3")
    let engine = ParakeetEngine(folder: models)
    guard await engine.isInstalled else { return print("Parakeet isn't installed") }
    try await engine.prepareInstalled()
    for (voice, sentence) in [
      (
        "Samantha",
        "Please open the browser and look for a train to Vienna that leaves tomorrow morning at eight"
      ),
      (
        "Daniel",
        "Can you write a message to Anna and tell her that I will be ten minutes late for dinner tonight"
      ),
    ] {
      let clip = try GeneratedSpeech.samples(sentence, voice: voice, speed: 175)
      let samples =
        Array(repeating: Float(0), count: 3200) + clip + Array(repeating: 0, count: 28000)
      let start = MonotonicTime.now()
      let source = GeneratedSpeech(samples: samples, startTime: start)
      for try await event in engine.transcribe(try await source.start()) {
        guard case .transcript(let update) = event else { continue }
        let time = Int(update.at.milliseconds(since: start))
        print(
          "READ \(voice)|\(time)|\(update.isFinal ? 1 : 0)|\(update.stableText)|\(update.volatileText)"
        )
      }
    }
    await engine.unload()
  }
}
