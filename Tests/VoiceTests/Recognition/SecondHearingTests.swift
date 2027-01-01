import FluidAudio
import Testing
import WingsuitCore

@testable import Voice

@Suite struct SecondHearingTests {
  private func words(_ all: [(String, Float)]) -> [SecondHearing.Word] {
    SecondHearing.words(
      of: all.enumerated().map { index, token in
        TokenTiming(
          token: token.0, tokenId: 0, startTime: Double(index) / 10,
          endTime: Double(index + 1) / 10, confidence: token.1)
      })
  }

  /// Measured: the words it knows come to 1, and names it doesn't know don't.
  @Test func aNameWrittenDownByEar() throws {
    let words = words([
      (" P", 1), ("le", 1), ("ase", 1), (" pla", 1), ("y", 1), (" the", 0.99), (" s", 1),
      ("ong", 1), (",", 0.53), (" Mas", 0.92), ("k", 0.71), ("in", 0.55), ("a", 0.74),
      ("da", 0.93), (",", 0.85), (" and", 1), (" it", 1), (" up", 1), (".", 0.57),
    ])
    let parts = SecondHearing.parts(of: words, length: 2)
    let part = try #require(parts.first)
    #expect(parts.count == 1 && SecondHearing.text(of: words[part.words]) == "Maskinada")
    #expect(part.start == 0.9 && part.end == 1.5, "up to where the next word begins")
  }

  /// "Garotaji Panema", "becher Memuto": one name, though the recognizer was nearly sure of a part of it.
  @Test func whatBelongsTogether() {
    let one = words([(" hear", 1), (" Garotaji", 0.36), (" Panema", 0.77), (".", 0.6)])
    #expect(SecondHearing.parts(of: one, length: 2).map(\.words) == [1..<3])
    let gap = words([
      (" said", 1), (" which", 0.4), (" is", 0.97), (" gratitude", 0.3), (" and", 1),
    ])
    #expect(SecondHearing.parts(of: gap, length: 2).map(\.words) == [1..<4])
    let two = words([
      (" Lina", 0.4), (" and", 1), (" then", 1), (" Memuto", 0.3),
    ])
    #expect(SecondHearing.parts(of: two, length: 2).map(\.words) == [0..<1, 3..<4])
  }

  /// "Blinding Lights" and "grandma" were only said quickly.
  @Test func theSameAgainIsNothingToAskAbout() {
    #expect(SecondHearing.isSame("Blinding Lights", in: "blinding lights."))
    #expect(SecondHearing.isSame("grandma", in: "My grandma"))
    #expect(SecondHearing.isSame("lo-fi beats", in: "Lofi beats."))
    #expect(!SecondHearing.isSame("Maskinada", in: "Mas que nada"))
    #expect(!SecondHearing.isSame("art", in: "Party") && !SecondHearing.isSame("", in: "Party"))
  }

  @Test func nothingToAskAbout() {
    #expect(SecondHearing.parts(of: words([(" a", 0.2), (" to", 0.3)]), length: 1).isEmpty)
    #expect(SecondHearing.parts(of: words([(" open", 1), (" it", 0.9)]), length: 1).isEmpty)
    #expect(SecondHearing.parts(of: [], length: 1).isEmpty)
  }
}

@Suite struct FailuresTests {
  /// One failed reading used to end listening altogether.
  @Test func itOnlyGivesUpWhenItGoesOn() {
    var failures = Failures()
    let start = MonotonicTime.now()
    for second in 0..<40 {
      let isFine = failures.mayGoOn(at: start + .seconds(Double(second) * 5))
      #expect(isFine, "one every five seconds")
    }
    var all = Failures()
    let answers = (0..<12).map { all.mayGoOn(at: start + .seconds(Double($0) / 5)) }
    #expect(answers.dropLast().allSatisfy { $0 } && answers.last == false)
  }
}
