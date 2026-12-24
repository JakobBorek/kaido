import Foundation
import WingsuitCore

/// One spoken word, as it was written down and as it's compared.
struct Token: Equatable {
  /// With capitals and punctuation, for handing on.
  var raw: String
  /// Lower case, without punctuation or accents that recognizers mix up.
  var key: String
  /// Whether later audio may still change it.
  var isSettled: Bool
  /// The recognizer heard a break after it: a comma, a full stop.
  var endsPhrase: Bool
  var endsSentence: Bool

  init?(_ raw: Substring, isSettled: Bool) {
    self.raw = String(raw)
    self.isSettled = isSettled
    key = Self.key(raw)
    guard !key.isEmpty else { return nil }
    let last = raw.last { !"\"”’)]»".contains($0) }
    endsSentence = last.map { ".!?;:".contains($0) } ?? false
    endsPhrase = endsSentence || last == ","
  }

  static func key(_ word: Substring) -> String {
    var result = ""
    for character in word.lowercased() {
      if character == "’" || character == "'" {
        result.append("'")
      } else if character.isLetter || character.isNumber {
        result.append(character)
      } else if "+-&/@.".contains(character), !result.isEmpty {
        // "wi-fi", "a4/a5", "example.com". Dropped again at the end of a word.
        result.append(character)
      }
    }
    while let last = result.last, !last.isLetter, !last.isNumber { result.removeLast() }
    while let first = result.first, !first.isLetter, !first.isNumber { result.removeFirst() }
    return result
  }
}

/// An utterance so far, minus what the agent already has.
struct Speech {
  /// Not handed over yet.
  private(set) var rest: ArraySlice<Token>

  init(_ update: TranscriptUpdate, consumed: String) {
    var tokens = Self.tokens(update.stableText, isSettled: true)
    tokens += Self.tokens(update.volatileText, isSettled: update.isFinal)
    let used = Self.tokens(consumed, isSettled: true).map(\.key)
    rest = tokens[Self.start(after: used, in: tokens.map(\.key))...]
  }

  static func tokens(_ text: String, isSettled: Bool) -> [Token] {
    text.split(whereSeparator: \.isWhitespace).compactMap { Token($0, isSettled: isSettled) }
  }

  /// Settled words don't change, so what was handed over is normally the exact beginning. Should a
  /// recognizer revise one after all, the last word that still agrees decides. That way none is lost
  /// and none is said twice.
  private static func start(after used: [String], in all: [String]) -> Int {
    if all.starts(with: used) { return used.count }
    guard !used.isEmpty else { return 0 }
    // How much of the end of `used` appears around the place where it should be.
    for length in stride(from: min(3, used.count), through: 1, by: -1) {
      let tail = Array(used.suffix(length))
      let near = max(length, used.count - 2)...max(length, used.count + 2)
      for end in near.sorted(by: { abs($0 - used.count) < abs($1 - used.count) })
      where end <= all.count && Array(all[(end - length)..<end]) == tail {
        return end
      }
    }
    return min(used.count, all.count)
  }

  static func text(_ tokens: ArraySlice<Token>) -> String {
    tokens.map(\.raw).joined(separator: " ")
  }
}
