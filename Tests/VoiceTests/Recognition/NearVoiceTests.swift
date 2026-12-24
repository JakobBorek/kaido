import Foundation
import Testing

@testable import Voice

@Suite struct NearVoiceTests {
  /// Syllables: 120 ms of tone, 60 ms of quiet, at a level in decibels.
  private func speech(_ seconds: Double, _ decibels: Float) -> [Float] {
    let peak = pow(10, decibels / 20) * 1.414
    return (0..<Int(seconds * 16000)).map { index in
      index % 2880 < 1920 ? peak * sin(Float(index) * 0.08) : 0
    }
  }
  private func only(_ audio: [Float]) throws -> [Float] {
    let levels = NearVoice.levels(of: audio)
    return NearVoice.only(
      audio, levels, reference: try #require(NearVoice.reference(levels)))
  }
  private func energy(_ audio: ArraySlice<Float>) -> Float { audio.reduce(0) { $0 + $1 * $1 } }

  @Test func whoIsFurtherAwayIsSilenced() throws {
    let near = speech(2, -20)
    let far = speech(2, -36)
    let heard = try only(far + near + far)
    #expect(heard[32000..<64000].elementsEqual(near), "the user's words stay exactly as they were")
    // Just around the user's words a little of the other voice remains.
    #expect(energy(heard[0..<27000]) == 0 && energy(heard[69000...]) == 0)
  }

  @Test func aVoiceOnItsOwnStaysWhole() throws {
    let loudAndQuiet =
      speech(1, -20) + speech(0.3, -29) + speech(1, -24) + speech(0.2, -34) + speech(1, -21)
    #expect(try only(loudAndQuiet) == loudAndQuiet)
    // Quiet as a whole is fine too. Only the difference counts.
    let whisper = speech(2, -48)
    #expect(try only(whisper) == whisper)
  }

  @Test func aClapDoesNotCount() throws {
    var audio = speech(2, -30)
    for index in 16000..<17600 { audio[index] = index.isMultiple(of: 2) ? 0.9 : -0.9 }
    #expect(try only(audio) == audio)
  }

  @Test func tooLittleSoundSaysNothing() {
    #expect(NearVoice.reference(NearVoice.levels(of: speech(0.4, -20))) == nil)
    #expect(NearVoice.levels(of: []).isEmpty)
  }
}
