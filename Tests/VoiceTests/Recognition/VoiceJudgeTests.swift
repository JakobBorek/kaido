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
    #expect(stretches([(true, 3)]) == [])
    #expect(stretches([(true, 5)]) == [0.5], "“oh no” from the next room")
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

  @Test func aSecondIsEnoughToCompare() {
    func pieces(_ seconds: Double, isComplete: Bool = true) -> [Double] {
      VoiceJudge.pieces(
        of: .init(start: 500, end: 500 + Int(seconds * 16_000)), isComplete: isComplete
      ).map { ($0.seconds * 100).rounded() / 100 }
    }
    #expect(pieces(3) == [1, 1, 1])
    #expect(pieces(2.4) == [1, 1.4], "what's left over goes with the last one")
    #expect(pieces(0.8) == [0.8] && pieces(0.6) == [0.6] && pieces(0.4) == [])
    #expect(pieces(1.7, isComplete: false) == [1], "the rest may still get longer")
  }
}

/// The voice nearest to the microphone, learned without anybody teaching it.
@Suite struct NearestVoiceTests {
  private let me: [Float] = [1, 0, 0]
  private let you: [Float] = [0, 1, 0]

  @Test func itLearnsTheNearestOne() async {
    let nearest = NearestVoice()
    #expect(await nearest.likeness(me) == nil)
    for _ in 0..<3 { await nearest.learn(me, at: -24) }
    #expect(await nearest.isKnown(at: -24))
    var (mine, yours) = await (nearest.likeness(me) ?? 0, nearest.likeness(you) ?? 1)
    #expect(mine > 0.99 && yours < 0.01)
    // Somebody across the room doesn't change it.
    await nearest.learn(you, at: -40)
    (mine, yours) = await (nearest.likeness(me) ?? 0, nearest.likeness(you) ?? 1)
    #expect(mine > 0.99 && yours < 0.01)
    #expect(await nearest.count == 3)
  }

  /// The television spoke first.
  @Test func whoeverIsMuchLouderIsNearer() async {
    let nearest = NearestVoice()
    for _ in 0..<5 { await nearest.learn(you, at: -44) }
    #expect(await !nearest.isKnown(at: -24), "nobody knows yet who that is")
    await nearest.learn(me, at: -24)
    let mine = await nearest.likeness(me) ?? 0
    #expect(mine > 0.99)
    #expect(await nearest.count == 1)
  }

  @Test func theLessItKnowsTheLessItAccuses() {
    let limits = (1...8).map { NearestVoice.limit(knowing: $0, seconds: 1) }
    #expect(limits == limits.sorted() && limits[0] < 0.2)
    #expect(
      NearestVoice.limit(knowing: 5, seconds: 1) < NearestVoice.limit(knowing: 5, seconds: 3))
    #expect(NearestVoice.limit(knowing: 40, seconds: 9) < 0.5)
  }
}
