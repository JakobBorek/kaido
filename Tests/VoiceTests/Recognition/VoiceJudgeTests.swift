import Foundation
import Testing

@testable import Voice

@Suite struct VoiceJudgeTests {
  /// Loud and quiet, as [loud?, tenths of a second].
  private func levels(_ parts: [(Bool, Int)]) -> [Float] {
    parts.flatMap { isLoud, tenths in [Float](repeating: isLoud ? -20 : -60, count: tenths * 5) }
  }
  private func stretches(_ parts: [(Bool, Int)], isOver: Bool = true) -> [Double] {
    VoiceJudge.stretches(levels(parts), above: -31, offset: 0, isOver: isOver).map(\.seconds)
  }

  @Test func speechIsCutAtPausesAndIntoPieces() {
    #expect(stretches([(true, 16)]) == [1.6])
    #expect(stretches([(true, 40)]) == [1.6, 1.6, 0.8])
    #expect(stretches([(true, 37)]) == [1.6, 2.1], "what's left over is too short for itself")
    #expect(stretches([(true, 10), (false, 5), (true, 12)]) == [1, 1.2])
    #expect(stretches([(true, 5), (false, 2), (true, 5)]) == [1.2], "a short gap belongs to it")
    // Too short to tell whose it is, so nobody is accused.
    #expect(stretches([(true, 5)]) == [])
  }

  @Test func whatIsStillBeingSpokenWaits() {
    #expect(stretches([(true, 12)], isOver: false) == [])
    #expect(stretches([(true, 20)], isOver: false) == [1.6])
    #expect(stretches([(true, 10), (false, 5), (true, 5)], isOver: false) == [1])
  }

  @Test func placesCountFromTheStartOfTheSentence() {
    let found = VoiceJudge.stretches(
      levels([(false, 5), (true, 10)]), above: -31, offset: 1000, isOver: true)
    #expect(found == [VoiceJudge.Stretch(start: 1000 + 8000, end: 1000 + 24000)])
  }

  @Test func theLimitIsLenientForShortPieces() {
    #expect(VoiceJudge.limit(for: 0.8) < VoiceJudge.limit(for: 1.2))
    #expect(VoiceJudge.limit(for: 1.2) < VoiceJudge.limit(for: 1.6))
  }
}
