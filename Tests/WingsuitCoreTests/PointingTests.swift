import Testing
import WingsuitCore

@Suite struct PointingTests {
  @Test(arguments: [
    "Can you please click on that one", "Click that.", "What's this?", "Delete this",
    "Open that file for me",
    "Make this bigger", "Translate the selected text", "What does that mean?", "Put it over here",
    "Click on it", "Read this paragraph to me", "Klick das an", "Was ist das hier?",
    "Lösche diesen Ordner", "Mach das da weg", "Übersetze die markierten Wörter", "What is that?",
  ])
  func somethingOnTheScreenIsMeant(_ text: String) { #expect(Pointing.isMeant(by: text)) }

  @Test(arguments: [
    "Tell Anna that I'm late", "Write that the meeting is at three", "Open Safari",
    "What's the weather in Lisbon", "Make sure that it's quiet", "Is there anything new?",
    "Schreib Anna, dass ich später komme", "Play that funky music", "Send it",
  ])
  func nothingIsPointedAt(_ text: String) { #expect(!Pointing.isMeant(by: text)) }

  @Test(arguments: [
    "Click on that one", "Can you please click on that one?", "click that", "Click here.",
    "Press this button", "Hey Kaido, click on this.", "Klick hier", "Klick auf das da",
    "Drück darauf",
    "Tap that one, please", "Could you click on it", "Kaido, klick das bitte an",
  ])
  func onlyAClickIsWanted(_ text: String) { #expect(Pointing.asksForAClick(text)) }

  @Test(arguments: [
    "Click on that one and then open Mail", "Click the red one", "Click send",
    "Open this in Safari", "Select this text and copy it", "What's this?", "Click on Save",
    "Press this button twice", "Delete that one",
  ])
  func somebodyHasToThinkAboutIt(_ text: String) { #expect(!Pointing.asksForAClick(text)) }
}
