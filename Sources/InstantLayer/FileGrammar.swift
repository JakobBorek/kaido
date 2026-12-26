import Foundation
import WingsuitCore

/// "Sort my downloads by kind", "rename the photos on my desktop to Paris", "lösch alle Screenshots vom Schreibtisch": work on files that needs no model,
/// because it's said which files, where they are and what should happen. Everything else is for the model.
struct FileGrammar {
  let words: [Words.Word]
  let sentence: Words

  private var texts: [String] { words.map(\.text) }
  private static let small: Set = [
    "all", "the", "my", "of", "every", "alle", "die", "der", "das", "den", "dem", "meine", "meinen",
    "meinem", "meiner", "please", "bitte", "mal", "folder", "ordner", "files", "dateien",
  ]
  private static let links: Set = [
    "in", "on", "from", "inside", "im", "auf", "aus", "von", "vom", "at",
  ]

  func job() -> FileJob? {
    guard (2...16).contains(words.count) else { return nil }
    switch texts[0] {
    case "sort", "organize", "organise", "sortier", "sortiere", "ordne": return sort()
    case "rename", "benenn", "benenne", "nenn", "nenne": return rename()
    case "delete", "trash", "losch", "losche", "remove", "entfern", "entferne", "wirf":
      return trash()
    case "move", "put", "verschieb", "verschiebe", "bring": return move()
    case "zip", "compress", "komprimier", "komprimiere", "pack": return zip()
    default: return nil
    }
  }

  /// "All the photos on my desktop": the kind of files, the folder, and where it ends.
  private func what(from start: Int) -> (patterns: [String], folder: String, end: Int)? {
    var index = start
    func skip() { while index < texts.count, Self.small.contains(texts[index]) { index += 1 } }
    skip()
    guard index < texts.count, let patterns = FileWords.patterns(texts[index]), patterns != ["*"]
    else { return nil }
    index += 1
    guard index < texts.count, Self.links.contains(texts[index]) else { return nil }
    index += 1
    skip()
    guard index < texts.count, let folder = FileWords.folder(texts[index]) else { return nil }
    index += 1
    if index < texts.count, ["folder", "ordner"].contains(texts[index]) { index += 1 }
    return (patterns, folder, index)
  }

  private func sort() -> FileJob? {
    var rest = Array(texts.dropFirst())
    var to = "{kind}"
    if let by = rest.firstIndex(where: { ["by", "nach"].contains($0) }) {
      switch rest[(by + 1)...].filter({ !Self.small.contains($0) }).joined(separator: " ") {
      case "kind", "type", "file type", "art", "typ", "dateityp", "dateiart": break
      case "month", "date", "monat", "datum": to = "{year}-{month}"
      case "year", "jahr": to = "{year}"
      default: return nil
      }
      rest = Array(rest[..<by])
    }
    rest.removeAll { Self.small.contains($0) || Self.links.contains($0) }
    guard rest.count == 1, let folder = FileWords.folder(rest[0]) else { return nil }
    return FileJob(.move, folder: folder, files: ["*"], to: to)
  }

  private func rename() -> FileJob? {
    guard let (patterns, folder, end) = what(from: 1) else { return nil }
    var (from, to) = (end, texts.count)
    // "Benenn … in Paris um"
    if texts[0].hasPrefix("benenn") {
      guard texts.last == "um" else { return nil }
      to -= 1
    }
    if from < to, ["to", "in", "zu", "as", "nach"].contains(texts[from]) {
      from += 1
    } else if !texts[0].hasPrefix("nenn") {
      return nil
    }
    // "Paris 1, Paris 2 and so on", "Paris with numbers"
    if let number = (from..<to).first(where: { $0 > from && texts[$0] == "1" }) { to = number }
    for end in [
      ["with", "numbers"], ["with", "a", "number"], ["and", "number", "them"], ["mit", "nummern"],
      ["mit", "nummer"], ["numbered"], ["nummeriert"],
    ] where to - from > end.count && Array(texts[(to - end.count)..<to]) == end {
      to -= end.count
    }
    guard from < to, to - from <= 5,
      !texts[from..<to].contains(where: {
        ["and", "und", "by", "nach", "their", "its", "what"].contains($0)
      })
    else { return nil }
    let name = sentence.text(of: words[from..<to]).trimmingCharacters(in: .punctuationCharacters)
    guard !name.isEmpty else { return nil }
    return FileJob(.rename, folder: folder, files: patterns, to: "\(name) {n}", order: .date)
  }

  private func trash() -> FileJob? {
    guard let (patterns, folder, end) = what(from: 1) else { return nil }
    let rest = texts[end...]
    guard rest.isEmpty || Array(rest) == ["weg"] else { return nil }
    if texts[0] == "wirf", rest.isEmpty { return nil }
    return FileJob(.trash, folder: folder, files: patterns)
  }

  private func move() -> FileJob? {
    guard let (patterns, folder, end) = what(from: 1), end < texts.count,
      ["to", "into", "in", "nach", "zu"].contains(texts[end])
    else { return nil }
    let rest = texts[(end + 1)...].filter { !Self.small.contains($0) }
    guard rest.count == 1, let target = FileWords.folder(rest[0]), target != folder else {
      return nil
    }
    return FileJob(.move, folder: folder, files: patterns, to: target)
  }

  private func zip() -> FileJob? {
    guard let (patterns, folder, end) = what(from: 1) else { return nil }
    let rest = texts[end...].filter {
      !["together", "zusammen", "into", "a", "one", "zip", "in", "ein"].contains($0)
    }
    return rest.isEmpty ? FileJob(.zip, folder: folder, files: patterns) : nil
  }
}
