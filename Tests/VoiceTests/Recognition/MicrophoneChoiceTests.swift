import Testing

@testable import Voice

/// With AirPods, opening their microphone turned the music into a phone call.
struct MicrophoneChoiceTests {
  private func takesTheMacs(
    _ microphone: MicrophoneChoice.Way, _ output: MicrophoneChoice.Way, hasOne: Bool = true,
    lid: Bool = false
  ) -> Bool {
    MicrophoneChoice(microphone: microphone, output: output, hasBuiltIn: hasOne, isLidClosed: lid)
      .takesBuiltIn
  }

  @Test func wirelessHeadphonesGoOnPlaying() { #expect(takesTheMacs(.wireless, .wireless)) }

  @Test func whatIsSetIsTakenOtherwise() {
    #expect(!takesTheMacs(.builtIn, .other), "nothing special")
    #expect(!takesTheMacs(.other, .wireless), "somebody has a good microphone on the desk")
    #expect(!takesTheMacs(.wireless, .other), "nothing plays through them, so nothing is lost")
  }

  @Test func onlyAMicrophoneThatHearsIsTaken() {
    #expect(!takesTheMacs(.wireless, .wireless, hasOne: false), "a Mac mini has none")
    #expect(!takesTheMacs(.wireless, .wireless, lid: true), "it's switched off under the lid")
  }
}
