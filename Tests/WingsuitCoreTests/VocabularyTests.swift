import Foundation
import Testing

@testable import WingsuitCore

@Suite struct VocabularyTests {
  private let words = Vocabulary([
    VocabularyWord(text: "Kaido", heardAs: ["cairo"]),
    VocabularyWord(text: "Subway Surfers", heardAs: ["subway service"]),
    VocabularyWord(text: "Pharos"),
  ])

  @Test(arguments: [
    ("open kaido", "open Kaido"), ("Hey Kido, open Safari.", "Hey Kaido, open Safari."),
    ("open kai do please", "open Kaido please"), ("Cairo's settings", "Kaido's settings"),
    ("play Subway Service!", "play Subway Surfers!"),
    ("call customer service", "call customer service"),
    ("a trip to Cairo", "a trip to Kaido"), ("open pharos", "open Pharos"), ("", ""),
    ("the kitty and the cat did it", "the kitty and the cat did it"),
    ("open the first one", "open the first one"),
  ])
  func writesThemRight(_ heard: String, _ right: String) {
    #expect(words.corrected(heard) == right)
  }

  /// What the real recognizer wrote for the app's name.
  @Test(arguments: [
    ("Hey Kato, open safari.", "Hey Kaido, open safari."), ("Cato, stop.", "Kaido, stop."),
    ("Learn the word kado.", "Learn the word Kaido."), ("Hey Cairo, stop", "Hey Kaido, stop"),
    ("a flight to Cairo", "a flight to Cairo"), ("the cat and the kitty", "the cat and the kitty"),
  ])
  func knowsItsOwnName(_ heard: String, _ right: String) {
    guard AppIdentity.name == "Kaido" else { return }
    #expect(
      Vocabulary.ofUser(WingsuitSettings()).corrected(heard)
        == right.replacing("Hey Kaido", with: "Hey Kaido"))
    var settings = WingsuitSettings()
    settings.teach("Kato")
    #expect(
      Vocabulary.ofUser(settings).corrected("call Kato") == "call Kato", "the user's words win")
  }

  @Test func soundsCountMoreThanLetters() {
    let words = Vocabulary([VocabularyWord(text: "Kaido"), VocabularyWord(text: "Marco")])
    #expect(words.corrected("kato cato kado") == "Kaido Kaido Kaido")
    #expect(words.corrected("Marge and Mark") == "Marge and Mark")
  }

  @Test func spellingPutsAWrongLessonRight() {
    var settings = WingsuitSettings()
    _ = settings.applyWord(.learn("Farros"))
    let fix = VocabularyRequest("It's spelled P-H-A-R-O-S", before: "Learn the word Farros")
    #expect(fix == .correct(heard: "farros", right: "Pharos", again: "Learn the word Pharos"))
    if let fix { _ = settings.applyWord(fix) }
    #expect(
      settings.vocabulary.map(\.text) == ["Pharos"] && settings.vocabulary[0].heardAs == ["farros"])
  }

  private func lessons(_ heard: String, _ right: String) -> [String] {
    let real: Set = ["service", "subway", "open", "hey", "cairo", "safari", "chrome"]
    return Vocabulary.lessons(from: heard, to: right, isCommon: real.contains)
      .map { "\($0.heard) → \($0.right)" }
  }

  @Test func learnsFromACorrection() {
    #expect(lessons("open kido", "open Kaido") == ["kido → Kaido"])
    #expect(lessons("Hey Cairo, stop", "Hey Kaido, stop") == ["hey cairo → Hey Kaido"])
    #expect(
      lessons("play subway service", "play Subway Surfers") == ["subway service → Subway Surfers"])
    #expect(lessons("open Safari", "open Chrome").isEmpty, "a change of mind")
    #expect(lessons("open Safari", "open Safari and search").isEmpty)
    #expect(lessons("same", "same").isEmpty)
    #expect(lessons("open the blue one", "open the black one").isEmpty)
    #expect(lessons("open the first", "open the fourth").isEmpty)
  }

  @Test(
    arguments: [
      ("Learn the word Kaido.", nil, VocabularyRequest.learn("Kaido")),
      ("add Pharos to my vocabulary", nil, .learn("Pharos")),
      ("Learn the word K-A-I-D-O", nil, .learn("Kaido")),
      ("When I say kido, I mean Kaido.", nil, .correct(heard: "kido", right: "Kaido", again: nil)),
      ("wenn ich kido sage", nil, nil),
      (
        "No, I said Kaido.", "open kido",
        .correct(heard: "kido", right: "Kaido", again: "open Kaido")
      ),
      (
        "I said Kaido, not Kito", "open Kito now",
        .correct(heard: "Kito", right: "Kaido", again: "open Kaido now")
      ),
      (
        "It's spelled K A I D O", "hey Cairo",
        .correct(heard: "cairo", right: "Kaido", again: "hey Kaido")
      ),
      ("forget the word Kaido", nil, .forget("Kaido")), ("What words do you know?", nil, .list),
      // About the task, not about a word.
      ("No, I meant the blue one", "open the first note", nil), ("I said stop", "open Safari", nil),
      ("learn how to cook", nil, nil), ("add milk to the list", nil, nil),
      ("open Safari", nil, nil),
      ("I mean Chrome", "open Safari", nil), ("remember that Anna is my sister", nil, nil),
    ] as [(String, String?, VocabularyRequest?)])
  func hearsWhatToLearn(_ said: String, _ before: String?, _ wanted: VocabularyRequest?) {
    #expect(VocabularyRequest(said, before: before) == wanted)
  }

  @Test func theNewestCorrectionCounts() {
    var settings = WingsuitSettings()
    settings.teach("Kaito", heardAs: "kido")
    settings.teach("Kaido", heardAs: "Kido.")
    settings.teach("kaido")
    #expect(settings.vocabulary.map(\.text) == ["Kaito", "kaido"])
    #expect(settings.vocabulary.map(\.heardAs) == [[], ["kido"]])
    #expect(settings.standingInstructions.contains("Kaito, kaido"))
    #expect(settings.applyWord(.forget("Kaido")) == "Forgotten: Kaido.")
    #expect(settings.vocabulary.count == 1)
  }

  @Test func waitsForTheEndOfASentenceAboutWords() {
    for text in ["Learn the", "no, I said", "When I say ki", "it's spelled"] {
      #expect(VocabularyRequest.mayBegin(text), "\(text)")
    }
    for text in ["open Safari", "I need a flight", "play the song", "when is my flight"] {
      #expect(!VocabularyRequest.mayBegin(text), "\(text)")
    }
  }
}
