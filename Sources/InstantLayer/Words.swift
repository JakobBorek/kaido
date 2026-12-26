import Foundation

/// A sentence as comparable words that still know where they came from, so what isn't used can be
/// handed on exactly as the user said it.
struct Words {
  struct Word: Equatable {
    /// Lowercased, without accents.
    var text: String
    var range: Range<String.Index>
  }

  let original: String
  private(set) var all: [Word]

  init(_ original: String) {
    self.original = original
    all = Self.split(original)
  }

  var isEmpty: Bool { all.isEmpty }
  var count: Int { all.count }

  /// Punctuation and symbols become words of their own, apart from apostrophes inside a word and
  /// dots inside names such as `google.com`.
  private static func split(_ text: String) -> [Word] {
    var words: [Word] = []
    var start: String.Index?
    func close(at end: String.Index) {
      guard let begin = start else { return }
      words.append(Word(text: normalize(text[begin..<end]), range: begin..<end))
      start = nil
    }
    var index = text.startIndex
    while index < text.endIndex {
      let character = text[index]
      let next = text.index(after: index)
      let joinsWord =
        start != nil && "'’.".contains(character) && next < text.endIndex
        && (text[next].isLetter || text[next].isNumber)
      if character.isLetter || character.isNumber || joinsWord {
        start = start ?? index
      } else {
        close(at: index)
        if !character.isWhitespace {
          words.append(Word(text: normalize(text[index..<next]), range: index..<next))
        }
      }
      index = next
    }
    close(at: text.endIndex)
    return words
  }

  static func normalize(_ text: some StringProtocol) -> String {
    text.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil
    )
    .replacing("’", with: "'").replacing("\u{2011}", with: "-").replacing("\u{2010}", with: "-")
  }

  /// The original text of these words, from the first to the last.
  func text(of slice: ArraySlice<Word>) -> String {
    guard let first = slice.first, let last = slice.last else { return "" }
    return String(original[first.range.lowerBound..<last.range.upperBound])
  }

  mutating func dropLeading(_ fillers: [[String]]) {
    while let filler = fillers.first(where: { starts(with: $0) }) { all.removeFirst(filler.count) }
  }

  mutating func dropTrailing(_ fillers: [[String]]) {
    all = Self.droppingTrailing(all[...], fillers)
  }

  static func droppingTrailing(_ words: ArraySlice<Word>, _ fillers: [[String]]) -> [Word] {
    var words = words
    while let filler = fillers.first(where: { filler in
      words.count > filler.count && words.suffix(filler.count).map(\.text) == filler
    }) {
      words.removeLast(filler.count)
    }
    return Array(words)
  }

  private func starts(with filler: [String]) -> Bool {
    all.count > filler.count && all.prefix(filler.count).map(\.text) == filler
  }
}
