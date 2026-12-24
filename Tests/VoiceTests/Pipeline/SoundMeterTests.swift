import Foundation
import Testing
import WingsuitCore

@testable import Voice

@Suite struct SoundMeterTests {
  /// A second of a voice-like tone: a fundamental with two overtones, over the hiss of a room.
  private func readings(
    _ hertz: Double, loudness: Float, noise: Float = 0.0004, after meter: inout SoundMeter
  ) -> [SoundMeter.Reading] {
    var random = SystemRandomNumberGenerator()
    let samples = (0..<16_000).map { index -> Float in
      let turn = Double(index) / 16_000 * hertz * 2 * .pi
      let tone = sin(turn) + 0.6 * sin(2 * turn + 1) + 0.3 * sin(3 * turn + 2)
      return Float(tone) * loudness + Float.random(in: -noise...noise, using: &random)
    }
    return stride(from: 0, to: samples.count, by: 320).compactMap {
      meter.measure(AudioChunk(samples: Array(samples[$0..<$0 + 320]), startedAt: .now()))
    }
  }

  @Test func aRoomIsSilentAndAVoiceIsNot() {
    var meter = SoundMeter()
    let room = readings(0, loudness: 0, after: &meter)
    #expect(room.count >= 24 && room.suffix(15).allSatisfy { $0.level < 0.05 && $0.pitch == nil })
    // Someone far from the microphone, and someone close to it.
    #expect(readings(130, loudness: 0.01, after: &meter).suffix(10).allSatisfy { $0.level > 0.4 })
    #expect(readings(130, loudness: 0.2, after: &meter).suffix(10).allSatisfy { $0.level > 0.9 })
    let after = readings(0, loudness: 0, after: &meter)
    #expect(after.last?.level ?? 1 < 0.05, "calm again")
  }

  @Test func aHigherVoiceReadsHigher() throws {
    var last: Float = -1
    for hertz in [85.0, 120, 180, 260, 380] {
      var meter = SoundMeter()
      let pitch = try #require(readings(hertz, loudness: 0.1, after: &meter).last?.pitch)
      let expected = Float(log2(hertz / 75) / log2(420.0 / 75))
      #expect(abs(pitch - expected) < 0.06, "\(hertz) Hz")
      #expect(pitch > last)
      last = pitch
    }
  }
}
