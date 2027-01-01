import Testing
import WingsuitCore

/// Names as a speech recognizer writes them down. Asking back about them helps nobody: they have to be searched for.
@Suite struct LookupTests {
  @Test(arguments: [
    (
      "Could you go on YouTube and show me the latest um garden shit clip", "garden shit",
      "YouTube"
    ),
    ("No, the pull up a video of the channel garden shit.", "garden shit", "YouTube"),
    (
      "Okay um, now search of garden shit in the search bar on YouTube", "of garden shit",
      "YouTube"
    ),
    ("Garden shit is the name of the channel.", "Garden shit", "YouTube"),
    ("Play the newest video by the creator Garden SHI", "Garden SHI", "YouTube"),
    ("Search up Gardenshi", "Gardenshi", "Google"),
    ("Play the song Mas Que Nada", "Mas Que Nada", "Spotify"),
    (
      "Kaido, play Mas Que Nada by Sérgio Mendes on Spotify", "Mas Que Nada by Sérgio Mendes",
      "Spotify"
    ),
    ("Zeig mir das neueste Video von Gardenshi", "Gardenshi", "YouTube"),
  ])
  func theName(_ text: String, _ words: String, _ place: String) {
    let found = Lookup(text)
    #expect(found?.words == words && found?.place == place, "\(text): \(String(describing: found))")
  }

  /// Then nobody may look for a part of it only.
  @Test(arguments: [
    ("Could you show me the latest um garden shit video", true), ("Search for garden shit", true),
    ("Play a video by the creator Garden SHI", true), ("Play the song Mas Que Nada", false),
    ("Play a song by Sérgio Mendes", true), ("Show me the newest bike video on YouTube", false),
    ("Search for garden chairs", false),
  ])
  func whetherItsAName(_ text: String, _ isAName: Bool) {
    #expect(Lookup(text)?.isAName == isAName, "\(text): \(String(describing: Lookup(text)))")
  }

  @Test func aPartOfItIsNotAllOfIt() throws {
    let wish = try #require(Lookup("Show me the newest garden shit video"))
    #expect(wish.isMore(than: "garden") && wish.isMore(than: "newest garden video"))
    #expect(!wish.isMore(than: "Garden shit") && !wish.isMore(than: "gardenshi"))
    #expect(!wish.isMore(than: "garden chairs") && !wish.isMore(than: "newest video"))
  }

  @Test func thePageCounts() {
    #expect(
      Lookup("search for garden shit", page: "https://www.youtube.com/results?search_query=bike")?
        .place
        == "YouTube")
    #expect(Lookup("Write to Anna that I'm late") == nil)
  }
}

@Suite struct OrderWordsTests {
  @Test(arguments: [
    "Open Safari", "Can you open Safari", "Kaido, what's the time",
    "You silly thing, can you draw a bicycle",
    "No, I meant the other one", "It's called Gardenshi", "Öffne Safari", "Kannst du das lesen",
  ])
  func somethingToDo(_ text: String) { #expect(OrderWords.isOne(text), "\(text)") }

  @Test func aShortAnswerCounts() {
    #expect(OrderWords.isAnswer("Yes.") && OrderWords.isAnswer("No, Kaido"))
    #expect(OrderWords.isAnswer("Ja, genau") && OrderWords.isAnswer("Approve, please"))
    #expect(!OrderWords.isAnswer("Doc.") && !OrderWords.isAnswer("No idea where that is"))
  }

  /// What others in the room say isn't an order.
  @Test(arguments: [
    "The blue lamp was", "That's a good one.", "Lunch is over.",
    "Wir haben gestern alles aufgeräumt.",
    "And then she said we should all go", "You know",
  ])
  func onlyTalk(_ text: String) { #expect(!OrderWords.isOne(text), "\(text)") }
}
