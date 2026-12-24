import WingsuitCore

/// Live speech, prompt and calm. Measured on the real recognizer: it reads the whole sentence anew every 0.2 s,
/// and only the word being spoken at that moment is a guess ("bra." becomes "browser"). So every word shows
/// as soon as the next one begins, or as soon as the speaker pauses. What's shown never goes away again.
struct SteadyWords: Equatable {
  /// Nobody says more than two words in a fifth of a second. More at once is the recognizer dreaming.
  private static let most = 2

  private(set) var shown: [String] = []
  private var last: [String] = []
  private(set) var utterance: Int?

  var text: String { shown.joined(separator: " ") }

  mutating func hear(_ update: TranscriptUpdate) {
    if update.utterance != utterance {
      self = SteadyWords()
      utterance = update.utterance
    }
    var words = update.text.split(whereSeparator: \.isWhitespace).map(String.init)
    if update.isFinal {
      shown = words
      return
    }
    // It ends every guess with a full stop or a question mark, wherever the sentence is.
    if let end = words.last { words[words.count - 1] = Self.unfinished(end) }
    let isPause = words.count == last.count && Self.plain(words.last) == Self.plain(last.last)
    let ready = isPause ? words.count : words.count - 1
    last = words
    guard ready > 0 else { return }
    // A word that was read differently is put right in its place. Capitals and commas aren't worth it.
    for index in 0..<min(ready, shown.count)
    where Self.plain(shown[index]) != Self.plain(words[index]) {
      shown[index] = words[index]
    }
    if ready > shown.count {
      shown += words[shown.count..<min(ready, shown.count + Self.most)]
    }
  }

  private static func unfinished(_ word: String) -> String {
    var word = word
    while let mark = word.last, !mark.isLetter, !mark.isNumber, word.count > 1 { word.removeLast() }
    return word
  }

  private static func plain(_ word: String?) -> String {
    (word ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
  }
}
