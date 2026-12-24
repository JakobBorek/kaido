import Foundation
import Testing
import WingsuitCore

@testable import SpeculationA

@Suite struct CorpusTests {
  private static let speculator = GrammarSpeculator(apps: installed)

  @Test func thereAreEnoughTranscripts() {
    #expect(Transcript.all.count >= 250)
    #expect(Set(Transcript.all.map { $0.parts.map(\.text) }).count == Transcript.all.count)
  }

  @Test(arguments: Transcript.all)
  func everySentenceEndsWellUnder(_ transcript: Transcript) {
    let replay = Replay(transcript, Self.speculator)
    #expect(replay.mistakes.isEmpty, "\(replay.mistakes)")
  }

  /// How much time the user gains. Fails when a change quietly makes it slower.
  @Test func itStartsEarly() {
    var (possible, leads, words, slowest): (Int, [Double], [Double], Double) = (0, [], [], 0)
    for transcript in Transcript.all {
      let replay = Replay(transcript, Self.speculator)
      slowest = max(slowest, replay.slowest)
      // Somebody who takes it back at once gains nothing from an early start.
      guard transcript.parts.count > 1, transcript.parts[0].early, transcript.parts[1].kind != "c"
      else { continue }
      possible += 1
      if replay.lead == nil { print("late: \(transcript.testDescription)") }
      if let lead = replay.lead {
        leads.append(lead.milliseconds)
        words.append(Double(lead.words))
      }
    }
    leads.sort()
    words.sort()
    guard !leads.isEmpty else { return #expect(Bool(false), "nothing starts early") }
    print(
      "grammar: \(leads.count) of \(possible) start early, median "
        + "\(Int(leads[leads.count / 2])) ms and \(Int(words[words.count / 2])) words before the end, "
        + String(format: "slowest decision %.2f ms", slowest))
    #expect(Double(leads.count) > 0.85 * Double(possible))
    #expect(leads[leads.count / 2] > 750)
  }
}
