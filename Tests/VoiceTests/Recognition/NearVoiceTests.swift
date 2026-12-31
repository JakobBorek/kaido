import Foundation
import Testing

@testable import Voice

/// Being quieter removes nothing by itself. It only says where to look closer.
@Suite struct NearVoiceTests {
  /// Syllables of 120 ms with short gaps, so loud and quiet, as in speech.
  private func speech(_ seconds: Double, _ decibels: Float) -> [Float] {
    let level = pow(10, decibels / 20) * 1.6
    return (0..<Int(seconds * 16_000)).map { index in
      index % 2560 < 1920 ? level * sin(Float(index) * 0.2) : 0.0004 * sin(Float(index) * 0.05)
    }
  }
  private func silence(_ seconds: Double) -> [Float] {
    (0..<Int(seconds * 16_000)).map { 0.0004 * sin(Float($0) * 0.05) }
  }

  private func quieter(_ audio: [Float]) throws -> [NearVoice.Quieter] {
    let levels = NearVoice.levels(of: audio)
    return NearVoice.quieter(
      levels, reference: try #require(NearVoice.reference(levels)))
  }

  @Test func somebodyAcrossTheRoomIsFound() throws {
    let found = try quieter(speech(1.5, -20) + silence(0.4) + speech(2, -36) + silence(0.5))
    #expect(found.count == 1)
    let one = try #require(found.first)
    #expect(abs(one.seconds - 2) < 0.2 && !one.isLast && !one.isBeside)
    #expect(one.level > -40 && one.level < -30)
  }

  @Test func aVoiceOnItsOwnHasNothingBesideIt() throws {
    #expect(try quieter(speech(2, -20)).isEmpty)
    // Syllables that are quieter lie right beside loud ones.
    #expect(try quieter(speech(1, -20) + speech(1, -28) + silence(0.5)).isEmpty)
  }

  @Test func aClickIsNobody() throws {
    let click = [Float](repeating: 0.02, count: 640)
    #expect(try quieter(speech(1.5, -20) + silence(0.6) + click + silence(0.6)).isEmpty)
  }

  @Test func whatIsStillBeingSaidIsTheLast() throws {
    let found = try quieter(speech(1.5, -20) + silence(0.4) + speech(1, -36))
    #expect(found.last?.isLast == true)
  }

  @Test func tooLittleSoundSaysNothing() {
    #expect(NearVoice.reference(NearVoice.levels(of: speech(0.3, -20))) == nil)
  }

  @Test func aSoftBeginningGoesBackToTheQuietBeforeIt() {
    // It was loud enough only at the end, and it began 1.2 seconds before that.
    let sound = silence(0.7) + speech(1.2, -52)
    let start = NearVoice.beginning(of: sound, lead: 9600)
    #expect(
      start < 11_200 && start > 4_000, "from just before the first word on, not from \(start)")
    // Nothing but quiet: the usual bit.
    #expect(NearVoice.beginning(of: silence(2), lead: 9600) == 32_000 - 9600)
    // Somebody has been talking all the time: all there is.
    #expect(NearVoice.beginning(of: speech(2, -40), lead: 9600) == 0)
  }
}
