import Testing
import WingsuitCore

@Suite struct StopWishTests {
  /// The name in front of it is often written down as something else, and something else is said behind it.
  @Test(arguments: [
    ("You kinda stop everything and write.", "write."),
    (
      "No wait, stop it. You silly thing. Could you please open the big folder",
      "You silly thing. Could you please open the big folder"
    ),
    ("Stop", ""), ("Stop.", ""), ("Stop!", ""), ("Kaido, stop.", ""), ("Stop it", ""),
    ("Kaido stop what you're doing", ""), ("Hey Kaido, can you stop please", ""),
    ("No, stop, that's wrong", "that's wrong"), ("I said stop", ""), ("Stop stop stop", ""),
    ("Stop doing that and open Spotify", "open Spotify"),
    ("Okay stop. Play Mas Que Nada", "Play Mas Que Nada"),
    ("Please stop talking", ""), ("Stop, bro", "bro"), ("Just fucking stop", ""),
    ("Cancel that", ""), ("Kaido, stop. The bell rang.", "The bell rang."),
    ("Leave it on the table. Kaido, stop.", ""), ("Lunch is over Kaido stop", ""),
    ("You can stop now", ""), ("Stopp", ""), ("Kannst du bitte stopp machen, halt", ""),
    ("Hör zu, stopp das jetzt", ""),
  ])
  func itStops(_ text: String, _ rest: String) {
    #expect(StopWish.find(in: text)?.rest == rest, "\(text)")
  }

  @Test(arguments: [
    "Stop the music", "Stop the video", "Stop the timer", "Kaido, stop the music", "Don't stop",
    "I told him to stop", "Where is the bus stop", "Stop at the first result", "Stop dictating",
    "Stop listening", "Cancel my subscription", "He stops there", "Never stop learning",
    "How do I stop the recording", "Write stop on the sign", "Halt mal die Tasche",
  ])
  func somethingElseIsMeant(_ text: String) { #expect(StopWish.find(in: text) == nil, "\(text)") }

  /// "Stop" may still become "stop the music". Once something else has begun behind it, it can't.
  @Test func whenItsCertain() {
    #expect(StopWish.find(in: "Kaido, stop")?.isCertain == false)
    #expect(StopWish.find(in: "Stop that. Open")?.isCertain == true)
  }
}
