import Foundation

/// Finds fractions and powers in plain text, so they can be written the way people write them: one number
/// above the other with a line between them, and powers small and raised.
public enum MathNotation {
  public enum Piece: Sendable, Hashable {
    case text(String)
    case fraction(top: String, bottom: String)
    case power(String)
  }

  /// "1 2/5 + x^2" is "1", two fifths, "+ x" and a raised 2.
  public static func pieces(of text: String) -> [Piece] {
    var pieces: [Piece] = []
    var rest = Substring(text)
    var before: Character?
    func add(_ part: Substring) {
      guard !part.isEmpty else { return }
      if case .text(let last)? = pieces.last {
        pieces[pieces.count - 1] = .text(last + part)
      } else {
        pieces.append(.text(String(part)))
      }
    }
    while !rest.isEmpty {
      if before.map({ !isPartOfWord($0) }) ?? true, let match = rest.prefixMatch(of: fraction),
        isOver(rest[match.range.upperBound...])
      {
        // In "1 2/5" the fraction belongs to the 1, so it moves closer.
        if case .text(let last)? = pieces.last, last.last == " ",
          last.dropLast().last?.isNumber == true
        {
          pieces[pieces.count - 1] = .text(last.dropLast() + "\u{2009}")
        }
        pieces.append(.fraction(top: bare(match.1), bottom: bare(match.2)))
        before = rest[..<match.range.upperBound].last
        rest = rest[match.range.upperBound...]
      } else if before != nil, let match = rest.prefixMatch(of: caret) {
        pieces.append(.power(String(match.1 ?? match.2 ?? match.3 ?? "")))
        before = "0"
        rest = rest[match.range.upperBound...]
      } else if before != nil, let first = rest.first, lowered[first] != nil {
        let raised = rest.prefix { lowered[$0] != nil }
        pieces.append(.power(String(raised.compactMap { lowered[$0] })))
        before = "0"
        rest = rest.dropFirst(raised.count)
      } else {
        before = rest.first
        add(rest.prefix(1))
        rest = rest.dropFirst()
      }
    }
    return pieces
  }

  /// For text fields, which know nothing but characters: "x²", "2 ¾", "¹³⁄₂₅".
  public static func plain(_ text: String) -> String {
    pieces(of: text).map { piece in
      switch piece {
      case .text(let text): text
      case .power(let power): characters(power, raised) ?? "^(\(power))"
      case .fraction(let top, let bottom):
        single["\(top)/\(bottom)"]
          ?? characters(top, raised).flatMap { top in
            characters(bottom, sunk).map { top + "\u{2044}" + $0 }
          } ?? "(\(top))/(\(bottom))"
      }
    }.joined()
  }

  // MARK: Dictating

  /// "x squared plus two fifths" is "x² + ⅖". Only when it's clearly a sum: "two thirds of the people" and
  /// "on 24/12" stay as they were said.
  public static func dictated(_ text: String) -> String {
    let words = " " + text.lowercased() + " "
    guard cues.contains(where: { words.contains($0) }) else { return text }
    var text = text
    text.replace(powerOf) { "\($0.1)^{\(digits($0.2))}" }
    text.replace(squared) {
      "\($0.1)^\($0.2.lowercased().hasPrefix("s") || $0.2.lowercased() == "quadrat" ? 2 : 3)"
    }
    text.replace(over) { "\(digits($0.1))/\(digits($0.2))" }
    text.replace(parts) { match in
      let whole = match.1.map { digits($0) + " " } ?? ""
      let bottom = denominators.first { match.3.lowercased().hasPrefix($0.0) }?.1 ?? 1
      return "\(whole)\(digits(match.2))/\(bottom)"
    }
    for (word, sign) in [
      ("plus", "+"), ("minus", "−"), ("times", "·"), ("equals", "="), ("mal", "·"), ("gleich", "="),
    ] {
      text = text.replacing(
        try! Regex("(?i)(?<before>[\\w)}]) \(word) (?=[\\w(])").asciiOnlyWordCharacters(false)
      ) { "\($0.output["before"]?.substring ?? "") \(sign) " }
    }
    return plain(text)
  }

  private static let cues = [
    " squared", " cubed", " to the power of ", " hoch ", " plus ", " minus ", " times ", " equals ",
    " divided by ", " = ", " + ", " quadrat", " over ", " gleich ", " fraction",
  ]
  private static let numbers = [
    "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
    "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    "twenty",
  ]
  private static let denominators = [
    ("hal", 2), ("third", 3), ("quarter", 4), ("fourth", 4), ("fifth", 5), ("sixth", 6),
    ("seventh", 7), ("eighth", 8), ("ninth", 9), ("tenth", 10),
  ]

  private static func digits(_ word: some StringProtocol) -> String {
    numbers.firstIndex(of: word.lowercased()).map(String.init) ?? String(word)
  }

  nonisolated(unsafe) private static let powerOf =
    /\b(\d[\d.,]*|[a-z]) (?:to the power of|hoch) (minus \d+|-?\d+|[a-z]\b|one|two|three|four|five|six|seven|eight|nine|ten)/
    .ignoresCase()
  nonisolated(unsafe) private static let squared =
    /\b(\d[\d.,]*|[a-z]) (squared|cubed|quadrat)\b/.ignoresCase()
  nonisolated(unsafe) private static let over =
    /\b(\d[\d.,]*|[a-z]|one|two|three|four|five|six|seven|eight|nine|ten) (?:over|divided by) (\d[\d.,]*\d|\d|[a-z]\b|one|two|three|four|five|six|seven|eight|nine|ten)/
    .ignoresCase()
  nonisolated(unsafe) private static let parts =
    /\b(?:(\d+|one|two|three|four|five|six|seven|eight|nine|ten) and )?(\d+|a|one|two|three|four|five|six|seven|eight|nine|ten) (half|halves|thirds?|quarters?|fourths?|fifths?|sixths?|sevenths?|eighths?|ninths?|tenths?)\b/
    .ignoresCase()

  // MARK: Reading

  private static func isPartOfWord(_ character: Character) -> Bool {
    character.isLetter || character.isNumber || "/.,:_-".contains(character)
  }

  /// "24/12/2026", "1/2-Zoll" and "a/bc" aren't fractions.
  private static func isOver(_ rest: Substring) -> Bool {
    guard let next = rest.first else { return true }
    if next.isLetter || next.isNumber || "/_".contains(next) { return false }
    return
      !(".,:-".contains(next) && rest.dropFirst().first.map { $0.isNumber || $0.isLetter } == true)
  }

  private static func bare(_ part: Substring) -> String {
    part.hasPrefix("(") && part.hasSuffix(")") ? String(part.dropFirst().dropLast()) : String(part)
  }

  // Regexes aren't Sendable, though these never change.
  nonisolated(unsafe) private static let fraction =
    /(\([^()\n]{1,40}\)|\d(?:[\d.,]*\d)?(?:[a-z](?:\^\d+)?)?(?:\^\d+)?|[a-zπ](?:\^\d+)?) ?[\/⁄÷] ?(\([^()\n]{1,40}\)|\d(?:[\d.,]*\d)?(?:[a-z](?:\^\d+)?)?(?:\^\d+)?|[a-zπ](?:\^\d+)?)/
  nonisolated(unsafe) private static let caret =
    /\^(?:\{([^{}\n]{1,20})\}|\(([^()\n]{1,20})\)|([-−+]?(?:\d(?:[\d.,]*\d)?|[A-Za-z])))/

  // MARK: Characters

  private static let raised: [Character: Character] = [
    "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸",
    "9": "⁹",
    "+": "⁺", "-": "⁻", "−": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ", "x": "ˣ",
    "a": "ᵃ",
    "b": "ᵇ", "m": "ᵐ", "k": "ᵏ", "t": "ᵗ", " ": " ",
  ]
  private static let sunk: [Character: Character] = [
    "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈",
    "9": "₉",
    "+": "₊", "-": "₋", "−": "₋", "=": "₌", "(": "₍", ")": "₎", "x": "ₓ", "a": "ₐ", "n": "ₙ",
    "m": "ₘ",
    "k": "ₖ", "t": "ₜ", " ": " ",
  ]
  private static let lowered = Dictionary(
    uniqueKeysWithValues: raised.filter { $0.key != " " && $0.key != "−" }.map {
      ($0.value, $0.key)
    })
  private static let single = [
    "1/2": "½", "1/3": "⅓", "2/3": "⅔", "1/4": "¼", "3/4": "¾", "1/5": "⅕", "2/5": "⅖", "3/5": "⅗",
    "4/5": "⅘", "1/6": "⅙", "5/6": "⅚", "1/7": "⅐", "1/8": "⅛", "3/8": "⅜", "5/8": "⅝", "7/8": "⅞",
    "1/9": "⅑", "1/10": "⅒",
  ]

  private static func characters(_ text: String, _ table: [Character: Character]) -> String? {
    let mapped = text.compactMap { table[$0] }
    return mapped.count == text.count ? String(mapped) : nil
  }
}
