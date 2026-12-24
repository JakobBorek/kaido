import Testing

@testable import WingsuitCore

@Suite struct DictationTests {
  @Test(arguments: [
    ("Hey Kaido, please dictate the following.", ""),
    ("Oh, I want to dictate the following", ""),
    ("I want to dictate something.", ""),
    ("Hei Kaido, I want to dictate the following.", ""),
    ("Heikido, dictate the following.", ""),
    ("Kaido, I want to dictate.", ""),
    ("Can you dictate this for me, please?", ""),
    ("Start dictation.", ""),
    ("Dictation mode", ""),
    ("Dictate.", ""),
    ("Dictate, please.", ""),
    ("Hey Cairo, dictated the following.", ""),
    ("Write down what I say", ""),
    ("Type the following.", ""),
    ("Hey Kaido, dictate the following: Dear Anna, thank you.", "Dear Anna, thank you."),
    ("Please dictate the following, please call me back.", "please call me back."),
    ("Dictate hello world, how are you?", "hello world, how are you?"),
    ("Ich möchte dir was diktieren.", ""),
    ("Hey Kaido, kannst du bitte das folgende diktieren?", ""),
    ("Diktat starten", ""),
    ("Schreib auf, was ich sage", ""),
  ])
  func begins(_ words: String, _ rest: String) { #expect(Dictation.start(words) == rest) }

  @Test(arguments: [
    "Dictate a message to Anna", "Dictate into Notes", "How do I dictate?",
    "I don't want to dictate.",
    "Write the following people a message", "The dictation was great.", "What is dictation?",
    "Stop dictating.",
    "Open Safari", "", "He wants to dictate everything.", "Open the dictation settings",
    "I dictated it yesterday.",
  ])
  func otherThingsDoNot(_ words: String) { #expect(Dictation.start(words) == nil) }

  /// What was said, what's written, and what follows. Nil when it goes on.
  @Test(arguments: [
    ("Kaido, stop dictating.", "", "" as String?),
    ("See you tomorrow. Kaido, stop dictating.", "See you tomorrow.", ""),
    ("See you tomorrow Kaido stop dictating", "See you tomorrow", ""),
    ("See you tomorrow, hey Kaido, stop dictating.", "See you tomorrow,", ""),
    ("See you tomorrow. Okay Kaido, please stop dictating now.", "See you tomorrow.", ""),
    ("Stop dictating.", "", ""),
    ("See you tomorrow. Heikido stopped dictating.", "See you tomorrow.", ""),
    ("See you tomorrow. Haido, stop dictating.", "See you tomorrow.", ""),
    ("Hei Kaido, stop dictating.", "", ""),
    ("Don't stop dictating.", "Don't stop dictating.", nil),
    ("See you tomorrow. Stop dictating and send it.", "See you tomorrow.", "send it."),
    ("Kaido, stop dictating. Open Safari.", "", "Open Safari."),
    ("That works. Hey Cairo, stop dictating.", "That works.", ""),
    ("That's it, Kaido.", "", ""),
    ("Talk soon. That's all, Kaido, thanks.", "Talk soon.", ""),
    ("Kaido, I'm done.", "", ""),
    ("Kaido stop", "", ""),
    ("Bis morgen. Kaido, Diktat beenden.", "Bis morgen.", ""),
    // Only text.
    ("I told him to stop dictating.", "I told him to stop dictating.", nil),
    ("They should stop dictating every step.", "They should stop dictating every step.", nil),
    ("I can't stop.", "I can't stop.", nil),
    ("We are done.", "We are done.", nil),
    ("That's it.", "That's it.", nil),
    ("Kaido is an app for the Mac.", "Kaido is an app for the Mac.", nil),
    ("Open Safari and buy milk.", "Open Safari and buy milk.", nil),
    ("Stop by the shop, please.", "Stop by the shop, please.", nil),
  ])
  func ends(_ words: String, _ text: String, _ then: String?) {
    var dictation = Dictation()
    let step = dictation.hear(words)
    #expect(step == then.map { .end(then: $0) } ?? .goOn)
    #expect(dictation.text == text)
    #expect(Dictation.isEnding(words) == (then != nil))
  }

  @Test func canBeThrownAway() {
    var dictation = Dictation()
    #expect(dictation.hear("Dear Anna.") == .goOn)
    #expect(dictation.hear("Kaido, cancel dictation.") == .cancel)
    #expect(dictation.hear("Kaido, never mind.") == .cancel)
    #expect(dictation.hear("Never mind the weather.") == .goOn)
  }

  private func text(_ pieces: String..., names: Set<String> = ["anna"]) -> String {
    var dictation = Dictation()
    for piece in pieces { _ = dictation.hear(piece, isCommon: { !names.contains($0) }) }
    return dictation.text
  }

  @Test func aPauseLeavesNoTrace() {
    #expect(
      text("Dear Anna.", "Thank you for.", "The dinner.") == "Dear Anna. Thank you for the dinner.")
    #expect(text("We met with.", "Anna yesterday.") == "We met with Anna yesterday.")
    #expect(text("I think that.", "I should go.") == "I think that. I should go.")
    #expect(text("It was great.", "The food too.") == "It was great. The food too.")
    #expect(text("dear Anna") == "Dear Anna")
  }

  @Test func linesAndSecondThoughts() {
    #expect(text("Dear Anna,", "New line.", "Thank you.") == "Dear Anna,\nThank you.")
    #expect(text("Dear Anna, new paragraph, thank you.") == "Dear Anna,\n\nThank you.")
    #expect(text("We have a new line of shoes.") == "We have a new line of shoes.")
    #expect(text("See you at six.", "Scratch that.", "See you at seven.") == "See you at seven.")
    #expect(text("One.", "Two.", "Kaido, start over.", "Three.") == "Three.")
    #expect(text("Um, so, uh, we could go.") == "So, we could go.")
    #expect(text("Wir treffen uns um acht.") == "Wir treffen uns um acht.")
    #expect(text("x squared plus two fifths") == "X² + ⅖")
  }

  @Test func aSmallBoxShowsTheEnd() {
    var dictation = Dictation()
    for number in 1...40 { _ = dictation.hear("This is sentence number \(number).") }
    let ending = dictation.ending(200)
    #expect(
      ending.hasPrefix("… ") && ending.hasSuffix("number 40.") && (90...202).contains(ending.count))
    let before = ending.prefix(20)
    _ = dictation.hear("Yes.")
    #expect(dictation.ending(200).hasPrefix(before), "the lines stay where they are")
    var short = Dictation()
    _ = short.hear("Hello.")
    #expect(short.ending(200) == "Hello.")
    var long = Dictation()
    _ = long.hear(String(repeating: "word ", count: 200))
    #expect(!long.ending(200).isEmpty)
  }
}
