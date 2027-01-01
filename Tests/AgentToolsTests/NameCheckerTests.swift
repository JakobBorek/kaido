import Testing
import WingsuitCore

@testable import AgentTools

@Suite struct NameCheckerTests {
  @Test func onlyWhatItWasAskedAbout() {
    let answer =
      "Here you go: {\"Serji Mendis\": \"Sérgio Mendes\", \"Lina\": \"Lina\", \"singer\": \"dancer\"}"
    let text = "My favourite singer is Serji Mendis, says Lina."
    #expect(
      NameChecker.read(answer, for: [WordsByEar("Serji Mendis"), WordsByEar("Lina")], in: text)
        == ["Serji Mendis": "Sérgio Mendes"])
    #expect(NameChecker.read("I don't know these.", for: [WordsByEar("Lina")], in: text).isEmpty)
    let explained =
      "{\"Maskinada\": \"This is most likely the Brazilian song Mas Que Nada by Sérgio Mendes\"}"
    #expect(
      NameChecker.read(explained, for: [WordsByEar("Maskinada")], in: "Play Maskinada").isEmpty,
      "an explanation is no name")
    #expect(
      NameChecker.read(
        "{\"Maskinada\": \"Mas Que Nada\"}", for: [WordsByEar("Maskinada")], in: "Play it"
      ).isEmpty, "nobody said that")
  }

  @Test func theQuestionNamesThem() {
    let question = NameChecker.question([
      WordsByEar("Maskinada", again: ["Mask nada", "Washkinada"]), WordsByEar("Fernwekit"),
    ])
    #expect(
      question.contains(
        "\n“Maskinada” (by itself: “Mask nada”, “Washkinada”)\n“Fernwekit”\nIn brackets"))
  }
}
