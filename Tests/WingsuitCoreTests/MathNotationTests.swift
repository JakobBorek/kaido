import Testing
import WingsuitCore

@Suite struct MathNotationTests {
  @Test func fractionsAndPowersAreFound() {
    #expect(
      MathNotation.pieces(of: "c) 4/25 + 9/25 = 13/25 = 0,52") == [
        .text("c) "), .fraction(top: "4", bottom: "25"), .text(" + "),
        .fraction(top: "9", bottom: "25"),
        .text(" = "), .fraction(top: "13", bottom: "25"), .text(" = 0,52"),
      ])
    #expect(
      MathNotation.pieces(of: "1 2/5") == [.text("1\u{2009}"), .fraction(top: "2", bottom: "5")])
    #expect(
      MathNotation.pieces(of: "(x + 1)/(2x^2)") == [.fraction(top: "x + 1", bottom: "2x^2")])
    #expect(MathNotation.pieces(of: "1.250.000/4") == [.fraction(top: "1.250.000", bottom: "4")])
    #expect(MathNotation.pieces(of: "a/b.") == [.fraction(top: "a", bottom: "b"), .text(".")])
    #expect(
      MathNotation.pieces(of: "x^2 + 10^{-3} + 2^(n+1) + r²") == [
        .text("x"), .power("2"), .text(" + 10"), .power("-3"), .text(" + 2"), .power("n+1"),
        .text(" + r"), .power("2"),
      ])
  }

  @Test(arguments: [
    "24/12/2026", "and/or", "https://a.b/c", "km/h", "Windows/Mac", "w/out", "5 km/h", "3-1/2-inch",
    "^_^ hi", "Seite 2 von 6", "",
  ])
  func ordinaryTextStaysText(_ text: String) {
    #expect(MathNotation.pieces(of: text).allSatisfy { if case .text = $0 { true } else { false } })
    #expect(MathNotation.plain(text) == text)
  }

  @Test(arguments: [
    ("x squared plus 3 x", "x² + 3 x"), ("X squared plus two fifths.", "X² + ⅖."),
    ("ten to the power of six", "ten to the power of six"), ("10 to the power of six", "10⁶"),
    ("13 over 25 equals 0.52", "¹³⁄₂₅ = 0.52"),
    ("Two and three quarters minus one half", "2\u{2009}¾ − ½"),
    ("x hoch 3 plus 1", "x³ + 1"), ("5 cubed", "5³"),
    ("Two thirds of the people left", "Two thirds of the people left"),
    ("Let's meet on 24/12 at my place", "Let's meet on 24/12 at my place"),
    ("The film is over in ten minutes", "The film is over in ten minutes"),
    ("I waited for half an hour", "I waited for half an hour"),
  ])
  func spokenSumsAreWrittenAsSums(_ said: String, _ written: String) {
    #expect(MathNotation.dictated(said) == written)
  }

  @Test(arguments: [
    ("x^2", "x²"), ("10^-3 m", "10⁻³ m"), ("2/5", "⅖"), ("1 3/4", "1\u{2009}¾"), ("13/25", "¹³⁄₂₅"),
    ("a^{10}", "a¹⁰"), ("(x+1)/2", "ˣ⁺¹⁄₂"), ("(y+1)/2", "(y+1)/(2)"),
  ])
  func textFieldsGetTheRightCharacters(_ written: String, _ expected: String) {
    #expect(MathNotation.plain(written) == expected)
  }
}
