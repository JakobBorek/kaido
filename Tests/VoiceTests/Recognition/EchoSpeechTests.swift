import Foundation
import Testing
import WingsuitCore

@testable import Voice

/// What recognition writes down while a song with words plays, with and without the filter. Computer voices and a
/// made-up song in sound files, nothing through the loudspeaker: `KAIDO_ECHO=1 scripts/test.sh --module Voice
/// --filter EchoSpeechTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KAIDO_ECHO"] != nil), .serialized)
struct EchoSpeechTests {
  private static let lyrics =
    "Hold the lantern over the river, sing it slowly, carry me home. Every window glows in the winter, "
    + "nobody ever dances alone. Turn around and follow the music, leave the morning far behind."

  /// Sung over chords, as loud as each other.
  private func song() throws -> [Float] {
    let voice = try GeneratedSpeech.samples(Self.lyrics, voice: "Samantha", speed: 150)
    let chords: [[Float]] = [
      [220, 277, 330], [196, 247, 294], [175, 220, 262], [165, 208, 247],
    ]
    return voice.enumerated().map { index, sample in
      let time = Float(index) / 16_000
      let chord = chords[Int(time / 1.6) % chords.count]
      let beat = exp(-3 * (time * 2).truncatingRemainder(dividingBy: 1))
      return sample + chord.reduce(0) { $0 + sin(2 * .pi * $1 * time) } * 0.03 * (0.4 + beat)
    }
  }

  private func heard(_ sound: [Float], _ engine: ParakeetEngine) async throws -> String {
    let quiet = [Float](repeating: 0, count: 24_000)
    let all = sound + quiet
    let start = MonotonicTime.now()
    let (stream, input) = AsyncStream<AudioChunk>.makeStream()
    for offset in stride(from: 0, to: all.count, by: 320) {
      input.yield(
        AudioChunk(
          samples: Array(all[offset..<min(offset + 320, all.count)]),
          startedAt: start + .seconds(Double(offset) / 16_000)))
    }
    input.finish()
    var words: [String] = []
    for try await event in engine.transcribe(stream) {
      if case .transcript(let update) = event, update.isFinal { words.append(update.text) }
    }
    return words.joined(separator: " | ")
  }

  @Test func theLyricsStayOut() async throws {
    let engine = ParakeetEngine(
      folder: URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3"))
    try #require(await engine.isInstalled)
    try await engine.prepareInstalled()
    let song = try song()
    let user = try GeneratedSpeech.samples(
      "Open the calendar and move the meeting to Friday.", voice: "Daniel", speed: 180)
    let begin = 6 * 16_000
    for loudness in [Float(0.15), 0.4, 0.9] {
      let echo = Room(delay: 420).echo(of: song, loudness: loudness)
      var both = echo
      for (index, value) in user.enumerated() where begin + index < both.count {
        both[begin + index] += value
      }
      print("--- song at \(loudness), \(song.count / 16_000) s")
      if loudness == 0.9 { print("both, as it was:   \(try await heard(both, engine))") }
      let alone = try await heard(clean(echo, played: song), engine)
      print("song, filtered:    \(alone)")
      let mixed = try await heard(clean(both, played: song), engine)
      print("both, filtered:    \(mixed)")
      let requests = alone.split(separator: "|").filter { !SongScraps.isOne(String($0)) }
      #expect(requests.count <= 1, "lyrics got through at \(loudness): \(requests)")
      #expect(mixed.lowercased().contains("calendar"), "the user was lost at \(loudness): \(mixed)")
    }
  }
}
