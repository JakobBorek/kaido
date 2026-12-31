import Testing
import WingsuitCore

@Suite struct MuteWishTests {
  @Test(arguments: [
    "Kaido, mute", "Hey Kaido, mute.", "Kaido mute please", "Stop listening",
    "Kaido, stop listening to me",
    "Mute yourself", "Turn off the microphone", "Hör auf zuzuhören", "Kaido, mach das Mikro aus",
    "Kaido, please mute", "Kyoto, please mute.", "Kind of please mute", "Hey kind of mute",
    "Kaido, can you mute for a second",
  ])
  func theMicrophoneIsMeant(_ text: String) { #expect(MuteWish.isMeant(by: text)) }

  @Test(arguments: [
    "Mute", "Mute the music", "Kaido, mute the Mac", "Stop", "Kaido, stop",
    "Stop listening to that song and play another",
    "Unmute", "I muted him", "What kind of mute is that", "Please mute the video",
  ])
  func somethingElseIsMeant(_ text: String) { #expect(!MuteWish.isMeant(by: text)) }
}

@Suite struct OwnPageTests {
  @Test(arguments: [
    ("Hey Kaido, check if there's an update for you", OwnPage.updates),
    ("Open Kaido's about page", .about), ("Show me your voice settings", .voice),
    ("Open your settings", .general), ("Kaido, open the AI models page of Kaido", .models),
    ("Zeig mir deine Einstellungen", .general), ("Is there a new version of Kaido?", .updates),
  ])
  func itsOwnPages(_ text: String, _ page: OwnPage) { #expect(OwnPage.asked(for: text) == page) }

  @Test(arguments: [
    "Open the settings", "Hey Kaido, open the settings", "Check for updates in the App Store",
    "Show me the about page of this website", "Open Safari", "How much is your budget",
  ])
  func otherPages(_ text: String) { #expect(OwnPage.asked(for: text) == nil) }
}

@Suite struct DictationOpeningTests {
  private func opening(_ text: String) -> Dictation.Opening? { Dictation.opening(text) }

  @Test(arguments: [
    ("Go to the prompt box and start dictating", "prompt box", ""),
    ("Hey Kaido, go to the prompt box and start dictating.", "prompt box", ""),
    ("Open Notes and dictate the following: Buy milk.", "Notes", "Buy milk."),
    ("Dictate the following into the prompt box", "prompt box", ""),
    (
      "Kaido, dictate the following into Notes: Dear Anna, thank you", "Notes",
      "Dear Anna, thank you"
    ),
    ("Can you click into the search field and then start dictation", "search field", ""),
    ("Geh in das Eingabefeld und fang an zu diktieren", "Eingabefeld", ""),
    ("Diktiere folgendes in die Notizen: Milch kaufen", "Notizen", "Milch kaufen"),
  ])
  func intoAPlace(_ text: String, _ place: String, _ words: String) {
    #expect(opening(text) == Dictation.Opening(place: place, words: words))
  }

  @Test func withoutAPlace() {
    #expect(opening("Hey Kaido, dictate the following: hello") == .init(words: "hello"))
    #expect(
      opening("Dictate this in German") == nil || opening("Dictate this in German")?.place == nil)
    #expect(opening("Start dictating in this field")?.place == nil)
    // It was written into the text once: "into the following prompt box".
    #expect(opening("Dictate into the following prompt box") == .init(place: "prompt box"))
    #expect(
      opening("Dictate into this prompt box: hello") == .init(place: "prompt box", words: "hello"))
    #expect(opening("Dictate in this document") == .init())
    #expect(opening("Dictate here: hello")?.words == "hello")
    #expect(opening("Go to the shop and buy milk") == nil)
    #expect(opening("Write a mail to Anna") == nil)
  }

  @Test func theOrderIsNoPartOfTheText() {
    #expect(
      opening("Hey Kaido, can you please dictate and enhance the following thing?")
        == .init(words: "", isPolished: true))
    #expect(opening("Dictate and improve the following: i goed home")?.words == "i goed home")
  }

  /// The recognizer made one word of the name and the order.
  @Test func theEndIsHeardHoweverItsWritten() {
    var dictation = Dictation()
    #expect(
      dictation.hear("That'd be great. Thank you. Catastrop dictating and send.")
        == .end(then: "send."))
    #expect(dictation.text == "That'd be great. Thank you.")
    var other = Dictation()
    #expect(other.hear("The workshop dictating style is old") == .goOn)
  }

  /// The word itself opens the box. What it's about is only known when they've said it.
  @Test func theBoxIsThereWithTheWord() {
    for words in [
      "Dictate", "Kaido, dictate", "Hey Kaido, please dictate", "Start dictating", "Diktiere",
    ] {
      #expect(opening(words) == .init(), "\(words)")
    }
    #expect(Dictation.isAnnounced("Go to the prompt box and start dictating"))
    #expect(!Dictation.isAnnounced("Dictate"))
    for words in ["What does dictate mean", "Don't dictate", "He dictates", "Open the dictionary"] {
      #expect(opening(words) == nil, "\(words)")
    }
  }

  /// "Goodbye, Kyoto" ended up in the text.
  @Test func goodbyeEndsIt() {
    for words in ["Goodbye, Kyoto.", "Okay, bye Kaido", "Tschüss Kaido"] {
      var dictation = Dictation()
      _ = dictation.hear("See you tomorrow.")
      #expect(dictation.hear(words) == .end(then: "hide"), "\(words)")
      #expect(dictation.text == "See you tomorrow.")
    }
    var letter = Dictation()
    #expect(letter.hear("Then we said goodbye. Kyoto was cold.") == .goOn)
    #expect(letter.hear("Say goodbye to Anna") == .goOn)
    #expect(Farewell.isMeant(by: "Goodbye, Kaido") && Farewell.isMeant(by: "Kaido, bye bye"))
    #expect(!Farewell.isMeant(by: "Bye") && !Farewell.isMeant(by: "Goodbye Anna"))
  }
}
