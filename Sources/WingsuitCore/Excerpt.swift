import Foundation

/// A long text, cut down to what somebody wants to know.
public enum Excerpt {
  /// What a large model reads in one go.
  public static let most = 24_000

  /// The whole text when it's short. Else one part of it, or the places that fit `about` best, in their order.
  public static func of(
    _ text: String, about: String?, part: Int?, most: Int = most
  ) -> (text: String, note: String?) {
    let text = text.replacing("\r\n", with: "\n").replacing(/\n{3,}/, with: "\n\n")
    let count = text.count
    guard count > most else { return (text, nil) }
    let parts = (count + most - 1) / most
    if let about, part == nil {
      let places = best(in: text, for: about, most: most)
      if !places.isEmpty {
        return (
          places.joined(separator: "\n[…]\n"),
          "These are the places about it, of \(count) letters in all. For everything ask for part 1 to \(parts)."
        )
      }
    }
    let wanted = min(max(1, part ?? 1), parts)
    let start = text.index(text.startIndex, offsetBy: (wanted - 1) * most)
    let end = text.index(start, offsetBy: most, limitedBy: text.endIndex) ?? text.endIndex
    return (String(text[start..<end]), "This is part \(wanted) of \(parts).")
  }

  /// How it begins and how it ends: enough to say what it's about, for whoever can't read all of it.
  public static func ends(of text: String, most: Int) -> String {
    guard text.count > most else { return text }
    return text.prefix(most * 2 / 3).trimmingCharacters(in: .whitespacesAndNewlines) + "\n[…]\n"
      + text.suffix(most / 3 - 5).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func best(in text: String, for about: String, most: Int) -> [String] {
    let wanted = Set(words(about).filter { $0.count > 2 && !small.contains($0) })
    guard !wanted.isEmpty else { return [] }
    let pieces = pieces(of: text, size: min(900, most / 9))
    let found = pieces.map { piece in
      let has = Set(words(piece))
      return wanted.reduce(into: [String: Double]()) { found, word in
        let closest = has.lazy.map { fit(word, $0) }.max() ?? 0
        if closest > 0 { found[word] = closest }
      }
    }
    // A word that's everywhere says little about where to look.
    let weight = Dictionary(
      uniqueKeysWithValues: wanted.map { word in
        let places = Double(found.count { $0[word] != nil } + 1)
        return (word, log(Double(pieces.count + 1) / places) + 0.1)
      })
    let scores = found.map { $0.reduce(0) { $0 + $1.value * (weight[$1.key] ?? 0) } }
    let ranked = scores.indices.filter { scores[$0] > 0 }.sorted { scores[$0] > scores[$1] }
    var (kept, size) = (Set<Int>(), 0)
    for index in ranked where size + pieces[index].count + 5 <= most {
      kept.insert(index)
      size += pieces[index].count + 5
    }
    return kept.sorted().map { pieces[$0].trimmingCharacters(in: .newlines) }
  }

  /// A few lines each, so that what belongs to a hit comes along. A paragraph as long as a page is cut after a sentence.
  private static func pieces(of text: String, size: Int) -> [String] {
    var pieces: [String] = []
    var piece = ""
    func add(_ words: Substring) {
      piece += words
      if piece.count > size {
        pieces.append(piece)
        piece = ""
      }
    }
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      var rest = line
      while rest.count > size * 3 / 2 {
        let limit = rest.index(rest.startIndex, offsetBy: size)
        let end = rest[limit...].range(of: ". ")?.upperBound ?? rest.endIndex
        // Without a full stop anywhere near it's cut between two words.
        let near = rest.index(limit, offsetBy: size, limitedBy: rest.endIndex) ?? rest.endIndex
        let cut = end <= near ? end : rest[limit...].firstIndex(of: " ") ?? near
        add(rest[..<cut])
        rest = rest[cut...]
      }
      add(rest + "\n")
    }
    if !piece.isEmpty { pieces.append(piece) }
    return pieces
  }

  private static func words(_ text: String) -> [String] {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }

  /// "Prices", "price" and "priced" are nearly one word, and "Kündigungsfrist" has to do with "Kündigung" and with "Frist".
  private static func fit(_ wanted: String, _ word: String) -> Double {
    if wanted == word { return 1 }
    let (short, long) = wanted.count < word.count ? (wanted, word) : (word, wanted)
    guard short.count >= 4 else { return 0 }
    if long.hasPrefix(short) { return long.count - short.count <= 3 ? 0.9 : 0.6 }
    if short.count >= 5, long.contains(short) { return 0.6 }
    let common = zip(short, long).prefix { $0 == $1 }.count
    return common >= 4 && common >= short.count - 2 ? 0.8 : 0
  }

  private static let small: Set = [
    "the", "and", "for", "are", "was", "what", "when", "where", "who", "how", "which", "does",
    "did", "has", "have", "this", "that", "there", "with", "from", "about", "say", "says", "find",
    "tell", "document", "page", "text", "pdf", "der", "die", "das", "den", "dem", "des", "und",
    "fur", "ist", "sind", "war", "hat", "wie", "was", "wann", "welche", "welcher", "steht", "sagt",
    "ein", "eine", "einen", "dokument", "seite", "hier", "drin", "mit", "von", "vom", "zum", "zur",
    "ich", "mir", "mein", "meine", "meinem", "you", "your", "can", "please", "bitte",
  ]
}
