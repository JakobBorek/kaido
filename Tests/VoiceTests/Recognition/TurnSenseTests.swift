import Foundation
import Testing

@testable import Voice

@Suite struct TurnSenseTests {
  /// Clearly in the middle of a thought a full stop means nothing, and the melody never makes anybody hurry.
  @Test(
    arguments: [
      ("Go to my downloads and find the newest PDF.", 0.05, 2000),
      ("Is that the last one?", 0.2, 1200),
      ("Go to my downloads and find the newest PDF.", 0.5, 1500),
      ("Go to my downloads and find the newest PDF.", 0.97, 850),
      ("Is that the last one?", 0.99, 650),
      ("Go to my downloads and", 0.99, 2500), ("stop", 0.1, 350), ("Click send.", 0.1, 250),
    ] as [(String, Float, Int)])
  func theMelodyOnlyAddsTime(_ text: String, _ sure: Float, _ milliseconds: Int) {
    #expect(Endpoint.patience(after: text, turn: sure) == .milliseconds(milliseconds))
    #expect(Endpoint.patience(after: text, turn: nil) == Endpoint.patience(after: text))
    #expect(Endpoint.patience(after: text, turn: sure) >= Endpoint.patience(after: text))
  }

  /// "Open Safari": there's nothing to wait for, unless the voice says that more is coming.
  @Test func aQuickCommandIsOverSooner() {
    func patience(_ turn: Float?) -> Duration {
      Endpoint.patience(after: "Turn up the volume.", turn: turn, isCommand: true)
    }
    #expect(patience(0.95) == .milliseconds(300) && patience(nil) == .milliseconds(300))
    #expect(patience(0.45) == .milliseconds(300) && patience(0.1) == .milliseconds(2000))
    #expect(Endpoint.patience(after: "stop", turn: 0.9, isCommand: true) == .milliseconds(350))
  }

  @Test func withoutTheFileNobodySaysAnything() async {
    let nobody = TurnSense(nil)
    await nobody.prepare()
    #expect(await nobody.finished([Float](repeating: 0.1, count: 32_000)) == nil)
  }

  @Test func theFileInTheProjectAnswers() async throws {
    let sense = TurnSense(
      URL(filePath: #filePath).deletingLastPathComponent().appending(
        path: "../../../Support/SmartTurn/smart_turn.mlmodelc"))
    await sense.prepare()
    let quiet = [Float](repeating: 0.0005, count: 32_000)
    let answer = try #require(await sense.finished(quiet))
    #expect((0...1).contains(answer))
    // Longer than it can hear: the end counts.
    #expect(await sense.finished([Float](repeating: 0.2, count: 300_000)) != nil)
    #expect(await sense.finished([0.1]) == nil)
  }
}
