import FluidAudio
import Foundation
import WingsuitCore

/// A name or a word of another language in the middle of a sentence is written down the way it sounds in the language around it: "Maskinada" for "Mas
/// Que Nada". The recognizer knows itself where it wasn't sure. Read by itself the same piece of sound comes out differently, and often nearer: with
/// both, a language model knows 38 of 46 such names, with the sentence alone 17 of 51 (`KIND=names scripts/errands.py`).
enum SecondHearing {
  struct Word: Equatable, Sendable {
    var text: String
    /// The least certain piece of it, 0 to 1.
    var least: Float
    var start: Double
    var end: Double
  }
  struct Part: Equatable, Sendable {
    /// Which words of the sentence.
    var words: Range<Int>
    var start: Double
    var end: Double
  }

  /// Every word it knows comes to nearly 1 in each of its pieces. "Maskinada" has one of 0.57.
  static let unsure: Float = 0.66
  /// Right beside such a word it's enough to be a little unsure: "Garotaji Panema".
  static let besideUnsure: Float = 0.9
  /// Where a word begins and ends is only known to a tenth of a second. So it's read three times, and each time a little more or less of it: how much
  /// later than it says they begin and end, in seconds.
  static let edges: [(start: Double, end: Double)] = [(0.08, 0.1), (0.16, -0.08), (0.24, 0)]

  static func words(of tokens: [TokenTiming]) -> [Word] {
    var result: [Word] = []
    for token in tokens {
      let piece = token.token.replacing("▁", with: " ")
      let text = piece.trimmingCharacters(in: .whitespaces)
      if result.isEmpty || piece.first == " " {
        result.append(Word(text: "", least: 1, start: token.startTime, end: token.endTime))
      }
      result[result.count - 1].text += text
      result[result.count - 1].end = token.endTime
      if text.contains(where: \.isLetter) {
        result[result.count - 1].least = min(result[result.count - 1].least, token.confidence)
      }
    }
    return result
  }

  /// Unsure words side by side belong together, with one that lies between two of them.
  static func parts(of words: [Word], length: Double) -> [Part] {
    var ranges: [Range<Int>] = []
    for (index, word) in words.enumerated()
    where word.least < unsure && bare(word.text).count > 2 {
      var range = index..<index + 1
      while range.lowerBound > 0, isBeside(words[range.lowerBound - 1]) {
        range = range.lowerBound - 1..<range.upperBound
      }
      while range.upperBound < words.count, isBeside(words[range.upperBound]) {
        range = range.lowerBound..<range.upperBound + 1
      }
      if let last = ranges.last, range.lowerBound - last.upperBound <= 1 {
        ranges[ranges.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
      } else {
        ranges.append(range)
      }
    }
    return ranges.map { range in
      Part(
        words: range, start: words[range.lowerBound].start,
        end: range.upperBound < words.count
          ? words[range.upperBound].start : min(length, words[range.upperBound - 1].end + 0.4))
    }
  }

  private static func isBeside(_ word: Word) -> Bool {
    word.least < besideUnsure && bare(word.text).count > 2
  }

  static func text(of words: ArraySlice<Word>) -> String {
    bare(words.map(\.text).joined(separator: " "))
  }

  /// "My grandma" has "grandma" in it, and "Lofi beats" is "lo-fi beats".
  static func isSame(_ heard: String, in again: String) -> Bool {
    func letters(_ text: String) -> [String] {
      text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    let (heard, again) = (letters(heard), letters(again))
    if !heard.isEmpty, heard.joined() == again.joined() { return true }
    guard !heard.isEmpty, again.count >= heard.count else { return false }
    return (0...(again.count - heard.count)).contains { again[$0...].starts(with: heard) }
  }

  static func bare(_ word: some StringProtocol) -> String {
    word.trimmingCharacters(in: .punctuationCharacters)
  }

  /// What it makes of a part when there's nothing around it. Nil when it reads the same again: then it was only mumbled, or it's a title everybody knows.
  static func read(_ part: Part, of words: [Word], in sound: [Float], _ models: Recognizers)
    async throws -> WordsByEar?
  {
    var result = WordsByEar(text(of: words[part.words]))
    let quiet = [Float](repeating: 0, count: 3200)
    for edge in edges {
      let from = max(0, Int((part.start + edge.start) * AudioChunk.sampleRate))
      let to = min(sound.count, Int((part.end + edge.end) * AudioChunk.sampleRate))
      guard to - from > 3200 else { continue }
      try Task.checkCancellation()
      // Any language that's written in Latin letters: a short piece comes out in Cyrillic otherwise, now and then.
      let read = try await models.decode(
        quiet + Array(sound[from..<to]) + quiet, language: .english)
      let again = bare(read.text.trimmingCharacters(in: .whitespacesAndNewlines))
      if isSame(result.heard, in: again) { return nil }
      if again.count > 2, !result.again.contains(again) { result.again.append(again) }
    }
    return result
  }
}
