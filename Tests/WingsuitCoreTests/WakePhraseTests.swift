import Testing

@testable import WingsuitCore

@Suite struct WakePhraseTests {
  @Test(arguments: [
    "Hey Kaido", "Hey Kaido, what time is it?", "hey, Kaido.", "Hey kai do open Safari",
    "Okay Kaido", "So, hey Kaido", "Hey Cairo, can you please", "Hi Kaito",
  ])
  func opens(_ text: String) { #expect(WakePhrase.opens(text)) }

  @Test(arguments: [
    "", "Hey", "Kaido", "Hey Kate, how are you?", "Hey guys", "I told him hey Kaido is great",
    "We flew to Cairo", "Kaido is an app", "Hey, did you see Kaido?",
  ])
  func staysClosed(_ text: String) { #expect(!WakePhrase.opens(text)) }

  @Test(arguments: [
    "Hey Kaido, actually never mind, don't call them anymore.", "Kaido, stop", "No, Kaido, hang up",
    "Hang up, Kaido.",
  ])
  func onThePhoneItsNameCounts(_ text: String) { #expect(WakePhrase.addresses(text)) }

  @Test(arguments: [
    "Hi Mum, how are you?", "Stop", "Yes, approve it", "I'll open Safari later", "",
  ])
  func theRestIsForSomebodyElse(_ text: String) { #expect(!WakePhrase.addresses(text)) }
}
