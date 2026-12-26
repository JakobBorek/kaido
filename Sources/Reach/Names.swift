import Foundation

/// Finds the thing somebody means by what they call it.
enum Names {
  /// Lower case, without accents, commas and the dots of "Export…".
  static func plain(_ text: String) -> String {
    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .replacing("’", with: "'").replacing("&", with: " and ")
    let kept = folded.map { $0.isLetter || $0.isNumber || "'-+#".contains($0) ? $0 : " " }
    return String(kept).split(separator: " ").joined(separator: " ")
  }

  static func words(_ text: String) -> [String] {
    plain(text).split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
  }

  private static let small: Set<String> = [
    "the", "a", "an", "my", "to", "of", "in", "on", "for", "with", "and", "app", "window", "tab",
    "page", "file", "folder", "document", "from", "at", "der", "die", "das", "den", "dem", "mein",
    "meine", "meinen", "ein", "eine", "einen", "zu", "zum", "zur", "in", "im", "auf", "fur", "mit",
    "und", "fenster", "ordner", "datei", "seite", "dokument", "von", "vom",
  ]

  /// 0 to 1: how well a name fits what was said. 1 is the name itself, and under a half it's something else.
  static func fit(_ said: String, _ name: String) -> Double {
    let (wanted, name) = (plain(said), plain(name))
    guard !wanted.isEmpty, !name.isEmpty else { return 0 }
    if wanted == name { return 1 }
    if wanted.filter({ $0 != " " && $0 != "-" }) == name.filter({ $0 != " " && $0 != "-" }) {
      return 0.98
    }
    let asked = words(wanted).filter { !small.contains($0) }
    let has = words(name)
    guard !asked.isEmpty else { return 0 }
    let found = asked.count { word in has.contains { alike(word, $0) } }
    let share = Double(found) / Double(asked.count)
    guard found > 0 else { return 0 }
    let extra = Double(max(0, has.filter { !small.contains($0) }.count - found))
    // Everything asked for is in the name: the fewer words it has besides, the better.
    return share * 0.9 - min(0.25, extra * 0.03)
  }

  /// The same word, also with another ending: "playlist" and "playlists", "Einstellung" and "Einstellungen".
  static func alike(_ a: String, _ b: String) -> Bool {
    if a == b { return true }
    let (short, long) = a.count < b.count ? (a, b) : (b, a)
    guard short.count >= 4, long.hasPrefix(short) else { return false }
    return long.count - short.count <= 3
  }

  /// The one that fits best, as long as it clearly does.
  static func best<T>(
    _ said: String, among things: [T], name: (T) -> String, atLeast limit: Double = 0.6
  ) -> T? {
    var best: (thing: T, fit: Double)?
    for thing in things {
      let fit = fit(said, name(thing))
      if fit >= limit, fit > best?.fit ?? 0 { best = (thing, fit) }
    }
    return best?.thing
  }

  /// A few that come close, for whoever has to choose again.
  static func near(_ said: String, among names: [String], most: Int = 8) -> [String] {
    var seen: Set<String> = []
    return names.map { ($0, fit(said, $0)) }.filter { $0.1 > 0.2 }.sorted { $0.1 > $1.1 }
      .map(\.0).filter { seen.insert($0).inserted }.prefix(most).map { $0 }
  }
}
