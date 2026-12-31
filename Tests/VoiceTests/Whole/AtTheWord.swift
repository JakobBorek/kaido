import AVFoundation
import Foundation
import InstantLayer
import SpeculationA
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent
@testable import Voice

/// How long after the word itself something can be seen: the box after "dictate", the app after "Spotify", the red microphone after "mute". Through the
/// real recognizer, at the speed it's spoken. `scripts/word_test.sh` runs it and says what it means.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_WORD_TEST"] == "1"))
struct AtTheWord {
  enum Wish: String { case box, app, mute, nothing }

  /// The word in brackets is the one it should react to.
  static let sentences: [(String, Wish)] = [
    ("Kaido, [dictate] the following. Dear Anna, thank you for the flowers.", .box),
    ("Please start [dictating]. I'll be there at eight.", .box),
    ("Can you [dictate] into the following prompt box, make the button blue.", .box),
    ("[Dictate]", .box),
    ("Open [Spotify] and play Blinding Lights by The Weeknd.", .app),
    ("Hey Kaido, can you open [Spotify] and then play something calm for me.", .app),
    ("Open [Safari] and look for flights to Lisbon.", .app),
    ("Play Brazilian funk on [Spotify] and make it a bit louder.", .app),
    ("Write to Anna on [WhatsApp] that I'm going to be ten minutes late.", .app),
    ("Open [Mail] and find the last message from Anna.", .app),
    ("Kaido, please [mute].", .mute), ("Kaido, [mute].", .mute), ("Stop [listening].", .mute),
    ("Kaido, open [Chrome] and go to the news.", .app),
    ("Okay Kaido, launch [WhatsApp].", .app),
    ("Open the door and tell me how far the walk is.", .nothing),
    ("Tell me what you think about Spotify and Safari.", .nothing),
    ("What does the word dictate mean in this sentence?", .nothing),
    ("Don't open Spotify, just tell me what's playing.", .nothing),
    ("Kaido, mute the music and pause the video.", .nothing),
    ("Could you please close Safari and hide the dock.", .nothing),
  ]

  @Test func itShows() async throws {
    let engine = ParakeetEngine(sense: Spoken.sense)
    try #require(await engine.isInstalled, "the speech files are missing in WINGSUIT_HOME")
    try await engine.prepareInstalled()
    await Spoken.sense.prepare()
    let environment = ProcessInfo.processInfo.environment
    let part = Int(environment["WINGSUIT_WORD_PART"] ?? "") ?? 0
    let parts = Int(environment["WINGSUIT_WORD_PARTS"] ?? "") ?? 1
    let voices = ["com.apple.voice.compact.en-US.Samantha", "com.apple.voice.compact.en-GB.Daniel"]
    print("voice\twish\tbefore\tnow\tsentence\treadings")
    var number = 0
    for voice in voices {
      for (sentence, wish) in Self.sentences
      where environment["WINGSUIT_WORD_ONLY"].map(sentence.contains) ?? true {
        defer { number += 1 }
        guard number % parts == part else { continue }
        let spoken = try await SpokenWords.make(sentence, voice: voice)
        let (before, now, readings) = try await react(to: spoken, wish, with: engine)
        func time(_ value: Double?) -> String { value.map { String(format: "%+.2f", $0) } ?? "-" }
        print(
          [
            voice.split(separator: ".").last.map(String.init) ?? "", wish.rawValue, time(before),
            time(now), sentence, readings,
          ].joined(separator: "\t"))
      }
    }
    await engine.unload()
  }

  /// Seconds after the end of the word: as it was up to version 1.8, and now.
  private func react(to spoken: SpokenWords, _ wish: Wish, with engine: ParakeetEngine) async throws
    -> (before: Double?, now: Double?, readings: String)
  {
    let catalog = MockAppCatalog([
      "Safari", "Mail", "Notes", "Calendar", "Spotify", "Music", "Chrome", "WhatsApp",
      "Photos",
    ])
    let instant = InstantCommands(
      catalog: catalog, actuator: MockActuator(), moves: MockDirectMoves(), clearDrawings: {})
    let grammar = GrammarSpeculator(apps: catalog.apps.value)
    let early = EarlyApp(
      resolve: catalog.resolve, sites: ["youtube", "google"], apps: catalog.installedApps)
    let quiet = [Float](repeating: 0, count: 12_000)
    let sound = quiet + spoken.samples + [Float](repeating: 0, count: 40_000)
    // The hum of a room, or the pauses would be quieter than any room is.
    let noisy = sound.enumerated().map { $1 + 0.0004 * sin(Float($0 * $0 % 7919)) }
    let start = MonotonicTime.now() + .milliseconds(50)
    let word = start + .seconds(0.75 + spoken.wordEnd)
    var (was, seen): (MonotonicTime?, MonotonicTime?)
    var last: String?
    var readings: [String] = []
    let stream = try await GeneratedSpeech(samples: noisy, startTime: start).start()
    for try await event in engine.transcribe(stream) {
      guard case .transcript(let update) = event, !update.text.isEmpty else { continue }
      let at = MonotonicTime.now()
      readings.append(String(format: "%+.2f ", (at - word).seconds) + update.text)
      let player: (String) -> Bool = {
        if case .direct(.play)? = instant.parse($0)?.command { true } else { false }
      }
      let isOpening = Dictation.opening(update.text) != nil
      let decision = grammar.consider(update, context: SpeculationContext())
      let (old, new): (Bool, Bool) =
        switch wish {
        case .box:
          (
            isOpening
              && (update.isFinal || update.isLikelyOver || Dictation.isAnnounced(update.text)),
            isOpening
          )
        case .mute:
          (
            update.isFinal && MuteWish.isMeant(by: update.text), MuteWish.isMeant(by: update.text)
          )
        case .app:
          (
            { if case .start(.instant(.openApp)) = decision { true } else { update.isFinal } }(),
            early.find(in: update.text, before: last) != nil
              || last.map(player) == true && player(update.text)
          )
        case .nothing:
          (
            false,
            !update.isFinal
              && (isOpening || early.find(in: update.text, before: last) != nil)
          )
        }
      if old { was = was ?? at }
      if new || old && wish != .nothing { seen = seen ?? at }
      last = update.text
      if update.isFinal { break }
    }
    return (
      was.map { ($0 - word).seconds }, seen.map { ($0 - word).seconds },
      readings.joined(separator: " | ")
    )
  }
}

/// A sentence of the computer's voice, and where one of its words ends.
struct SpokenWords: Sendable {
  var samples: [Float]
  /// In seconds.
  var wordEnd: Double

  private final class Speaker: @unchecked Sendable {
    let synthesizer = AVSpeechSynthesizer()
    let sound = Locked<[Float]>([])
    let words = Locked<[(location: Int, sample: Int)]>([])
    let rate = Locked<Double>(22_050)
  }

  static func make(_ sentence: String, voice: String) async throws -> SpokenWords {
    let plain = sentence.replacing("[", with: "").replacing("]", with: "")
    let marked = sentence.firstIndex(of: "[").map { opening -> Range<Int> in
      let from = sentence.distance(from: sentence.startIndex, to: opening)
      let to = sentence.distance(
        from: sentence.startIndex, to: sentence.firstIndex(of: "]") ?? opening)
      return from..<(to - 1)
    }
    let speaker = Speaker()
    let utterance = AVSpeechUtterance(string: plain)
    utterance.voice = AVSpeechSynthesisVoice(identifier: voice)
    try #require(utterance.voice != nil, "this voice isn't on the Mac: \(voice)")
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      let isOver = Locked(false)
      let finish = { @Sendable in
        let isFirst = isOver.update { over in
          defer { over = true }
          return !over
        }
        if isFirst { done.resume() }
      }
      speaker.synthesizer.write(
        utterance,
        toBufferCallback: { buffer in
          guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return finish() }
          speaker.rate.update { $0 = pcm.format.sampleRate }
          let count = Int(pcm.frameLength)
          let samples: [Float] =
            if let floats = pcm.floatChannelData?[0] {
              Array(UnsafeBufferPointer(start: floats, count: count))
            } else if let integers = pcm.int16ChannelData?[0] {
              UnsafeBufferPointer(start: integers, count: count).map { Float($0) / 32_768 }
            } else {
              []
            }
          speaker.sound.update { $0 += samples }
        },
        toMarkerCallback: { markers in
          speaker.words.update { words in
            for marker in markers where marker.mark == .word {
              words.append((marker.textRange.location, Int(marker.byteSampleOffset)))
            }
          }
        })
      DispatchQueue.global().asyncAfter(deadline: .now() + 15) { finish() }
    }
    let (sound, rate) = (speaker.sound.value, speaker.rate.value)
    try #require(!sound.isEmpty, "nothing was spoken")
    // The marks count bytes or samples, depending on the voice.
    let words = speaker.words.value.sorted { $0.location < $1.location }
    let most = words.map(\.sample).max() ?? 0
    let unit = most > sound.count ? Double(most) / Double(sound.count) > 2.2 ? 4.0 : 2.0 : 1.0
    let last = Double((sound.lastIndex { abs($0) > 0.003 } ?? sound.count) + 1)
    var end = last
    if let marked, let next = words.first(where: { $0.location >= marked.upperBound }) {
      end = Double(next.sample) / unit
      // A pause after the word isn't part of it.
      var index = min(sound.count, Int(end)) - 1
      while index > 0, abs(sound[index]) < 0.006 { index -= 1 }
      end = Double(index)
    }
    return SpokenWords(samples: resampled(sound, from: rate), wordEnd: end / rate)
  }

  private static func resampled(_ sound: [Float], from rate: Double) -> [Float] {
    guard rate != 16_000 else { return sound }
    let step = rate / 16_000
    return (0..<Int(Double(sound.count) / step)).map { index in
      let place = Double(index) * step
      let (left, share) = (Int(place), Float(place - Double(Int(place))))
      guard left + 1 < sound.count else { return sound[sound.count - 1] }
      return sound[left] * (1 - share) + sound[left + 1] * share
    }
  }
}
