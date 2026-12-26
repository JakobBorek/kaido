import Testing

@testable import WingsuitCore

@Suite struct SendWishTests {
  @Test(arguments: [
    "Click send", "Click send.", "click sent", "Kaido, click send please", "Press enter",
    "Hit enter now",
    "Press the enter key", "Okay, send it.", "Send", "Click send, click send", "Quick send",
    "Press the send button",
    "Klick auf senden", "Drück Enter", "Schick es ab", "Now hit send",
  ])
  func offItGoes(_ words: String) { #expect(SendWish.isMeant(by: words)) }

  @Test(arguments: [
    "Click settings", "Send it to Anna", "Send Anna the report", "Click the sender",
    "Press enter twice", "Enter my name",
    "Click", "Sand", "", "Kaido", "Send the message to Tom", "Return the book", "Press play",
  ])
  func somethingElse(_ words: String) { #expect(!SendWish.isMeant(by: words)) }

  @Test func theRestComesAfterwards() {
    #expect(SendWish.rest(after: "click send and open Safari") == "open Safari")
    #expect(SendWish.rest(after: "Send it, then stop the music.") == "stop the music.")
    #expect(SendWish.rest(after: "click send") == "" && SendWish.rest(after: "open Safari") == nil)
  }

  /// In a chat Return sends. In a mail or a text it begins a new line.
  @Test func eachAppHasItsKeys() {
    #expect(
      SendWish.chord(in: "net.whatsapp.WhatsApp") == "Return" && SendWish.chord(in: nil) == "Return"
    )
    #expect(SendWish.chord(in: "com.apple.mail") == "shift+super+d")
    #expect(SendWish.chord(in: "com.apple.Notes") == nil)
  }

  /// While a text is dictated it ends it, and none of the words get into the text.
  @Test(arguments: [
    ("See you tomorrow. Click send.", "See you tomorrow."), ("Click send", ""),
    ("See you tomorrow and click send", "See you tomorrow"),
    ("I'm on my way. Kaido, click send!", "I'm on my way."),
    ("Running late. Press enter.", "Running late."),
    ("Running late, stop dictating and click send.", "Running late,"),
    ("Thanks a lot! Hit send please", "Thanks a lot!"),
  ])
  func dictatedTextGoesOff(_ words: String, _ text: String) {
    var dictation = Dictation()
    let step = dictation.hear(words)
    guard case .end(let then) = step else {
      Issue.record("\(words): \(step)")
      return
    }
    #expect(SendWish.isMeant(by: then) && dictation.text == text, "\(dictation.text) | \(then)")
    #expect(Dictation.isSending(words))
  }

  @Test(arguments: [
    "Then you just click send", "You have to click send.", "Don't forget to press enter",
    "Fill in your name and press enter.",
    "When you click send it will be gone", "Please send it", "I'll send it.",
    "He said click settings",
  ])
  func onlyTalkingAboutIt(_ words: String) {
    var dictation = Dictation()
    #expect(dictation.hear(words) == .goOn && !Dictation.isSending(words))
  }
}
