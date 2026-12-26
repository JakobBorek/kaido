import Testing
import WingsuitCore

@Suite struct QuitWishTests {
  @Test(arguments: [
    "Quit Kaido", "quit kaido.", "Quit Kai Do", "Kaido, quit", "Hey Kaido, quit Kaido!",
    "Can you please quit Kaido?", "Quit Kaido right now", "Turn Kaido off",
    "Shut Kaido down, thanks", "Quit the Kaido app, thank you", "Okay, quit Kaido again",
    "Mach Kaido aus", "Kaido beenden", "Beende Kaido sofort", "Schalt Kaido bitte aus",
    "Kaido, turn yourself off",
  ])
  func theAppItselfIsMeant(_ words: String) { #expect(QuitWish.isMeant(by: words)) }

  /// What the recognizer has really made of it, with voices from six countries.
  @Test(arguments: [
    "Quit Kato.", "Quick Kato.", "Quick kai dough.", "Quick Ido", "Quit Ido.", "Quit KDO.",
    "Quick I don't.", "Okay, quick kido please.", "Quit Keto.", "Quit Guido", "Quit Kiddo",
    "Quit Kydoe", "Close Kai Dough", "Quit Kite", "Exit Caido", "Queet Kaido", "Kido, queed.",
  ])
  func howeverTheNameIsHeard(_ words: String) { #expect(QuitWish.isMeant(by: words)) }

  @Test(arguments: [
    "Quit", "Close", "Quit Safari", "Kaido, close the window", "Kaido, close it",
    "turn off the music", "Quit Coda", "Close Godot", "Quit Kitty", "Close Google Docs",
    "Quit Keynote", "end the call with Kai", "How do I quit Kaido?",
    "Write that Kaido should quit", "Kaido, turn off the light",
    "Quit Kaido's update and open Safari", "Mach das Fenster zu", "Kaido", "", "Hey Kaido",
    "Quick question", "Quick, open Safari", "Quit Audio", "Quick video", "Quick edit",
    "Close Ido", "Quite good", "Quick auto", "Quick note", "Kaido, quick!", "Quiet, Kaido",
  ])
  func somethingElseIsMeant(_ words: String) { #expect(!QuitWish.isMeant(by: words)) }

  /// Another app may really be called that.
  @Test func anotherAppWithThatNameIsClosedInstead() {
    #expect(!QuitWish.isMeant(by: "Quit Keto") { $0 == "keto" })
    #expect(QuitWish.isMeant(by: "Quit Kaido") { _ in true }, "but nobody else is called Kaido")
  }

  @Test func whoeverThinksAheadWaitsForTheName() {
    for words in [
      "Quit", "Hey Kaido, quit", "Close", "Quit K", "Quit Kai", "Close Ka", "Quick", "Quick I",
    ] {
      #expect(QuitWish.mayBegin(words), "\(words)")
    }
    for words in [
      "Close the", "Quit Safari", "Open", "Turn off the", "Close Google", "Quit Kaido",
      "Quick question",
    ] {
      #expect(!QuitWish.mayBegin(words), "\(words)")
    }
  }
}
