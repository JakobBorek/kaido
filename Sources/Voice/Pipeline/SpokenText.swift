import Foundation
import NaturalLanguage

/// Keep link labels and code contents, skip destinations and layout punctuation.
enum SpokenText {
  static func sentences(_ markdown: String) -> [String] {
    var fenced = false
    var sentences = [String]()
    let tokenizer = NLTokenizer(unit: .sentence)
    for raw in markdown.components(separatedBy: .newlines) {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("```") || line.hasPrefix("~~~") {
        fenced.toggle()
        continue
      }
      var cleaned = line
      if !fenced {
        if line.allSatisfy({ "-:_|* \t".contains($0) }) { continue }
        cleaned = cleaned.replacingOccurrences(
          of: #"^(?:#{1,6}\s+|>\s*|[-+*]\s+(?:\[[xX ]\]\s*)?|\d+[.)]\s+)+"#,
          with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: "|", with: ", ")
          .trimmingCharacters(in: CharacterSet.whitespaces.union(.init(charactersIn: ",")))
        if let formatted = try? AttributedString(
          markdown: cleaned,
          options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        {
          cleaned = String(formatted.characters)
        }
      }
      guard !cleaned.isEmpty else { continue }
      tokenizer.string = cleaned
      tokenizer.enumerateTokens(in: cleaned.startIndex..<cleaned.endIndex) { range, _ in
        var piece = cleaned[range]
        while piece.count > 240 {
          let cut =
            piece.prefix(240).lastIndex(where: \.isWhitespace)
            ?? piece.index(piece.startIndex, offsetBy: 240)
          let head = piece[..<cut].trimmingCharacters(in: .whitespaces)
          if !head.isEmpty { sentences.append(head) }
          piece = piece[cut...].drop(while: \.isWhitespace)
        }
        let tail = piece.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { sentences.append(tail) }
        return true
      }
    }
    return sentences
  }

  static func language(_ text: String) -> String? {
    guard text.count >= 8 else { return nil }
    return NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
  }
}
