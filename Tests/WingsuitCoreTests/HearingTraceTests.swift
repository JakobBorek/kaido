import Foundation
import Testing
import WingsuitCore

@Suite struct HearingTraceTests {
  private let start = MonotonicTime.now()
  private func at(_ seconds: Double) -> MonotonicTime { start + .seconds(seconds) }

  @Test func offItKeepsNothing() {
    let trace = HearingTrace()
    trace.note(.onset)
    #expect(trace.sentences.isEmpty)
    trace.isOn = true
    trace.note(.onset)
    #expect(trace.sentences.count == 1)
    // What was said is gone with the switch.
    trace.isOn = false
    trace.isOn = true
    #expect(trace.sentences.isEmpty)
  }

  @Test func oneLineSaysWhereWordsAndTimeWent() throws {
    let trace = HearingTrace()
    trace.isOn = true
    trace.note(.onset, at: start)
    trace.note(.kept, at: at(-0.24))
    trace.note(.confirmed, at: at(0.3))
    trace.note(.words("that"), at: at(1))
    trace.note(.words("that one"), at: at(1.4))
    trace.note(.silenced(.furtherAway, seconds: 0.4))
    trace.note(.silenced(.furtherAway, seconds: 1.1))
    trace.note(.lost(.furtherAway, seconds: 0, words: "Can you please click on"))
    trace.note(.over(pause: 0.85, why: "a full stop"), at: at(2.85))
    trace.note(.final("That one."), at: at(2.9))
    trace.note(.request, at: at(2.95))
    trace.note(.request, at: at(9))
    trace.note(.tool("click"), at: at(4))
    trace.note(.action("Clicking Save"), at: at(4.1))
    let sentence = try #require(trace.sentences.first)
    #expect(
      sentence.line
        == "“That one.”  kept from -0.24, a voice after 0.30, silenced 1.1 s, further away, "
        + "LOST “Can you please click on”, further away, 2 readings, over after 0.85 s of silence, a full stop, "
        + "request 0.95, click 2.00, done: Clicking Save 2.10")
    #expect(sentence.readings == ["  1.00  that", "  1.40  that one"])
  }

  @Test func theNextSentenceHasALineOfItsOwn() {
    let trace = HearingTrace()
    trace.isOn = true
    // Typed, so there's no sentence it could belong to.
    trace.note(.request)
    for _ in 1...3 {
      trace.note(.onset)
      trace.note(.request)
    }
    #expect(trace.sentences.map(\.notes.count) == [2, 2, 2])
  }
}
