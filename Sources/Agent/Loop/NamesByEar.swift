import WingsuitCore

/// What the model should know about a name that a speech recognizer has written down by ear. Without it, "the newest garden shit video" is a video about
/// gardens, and "Maskinada" a song that nobody finds.
enum NamesByEar {
  static func note(for text: String, _ byEar: [WordsByEar], page: String?) -> String? {
    let unknown = byEar.filter { text.localizedCaseInsensitiveContains($0.heard) }
    if !unknown.isEmpty {
      return
        "the speech recognizer doesn't know these words and wrote them down by ear, each time a little wrong: \(unknown.map(\.description).joined(separator: "; ")). Speak all the spellings aloud: which well-known name, title or phrase of any language sounds like that and fits? Use that one, spelled right. If you know none, search for it as it stands"
    }
    guard let wish = Lookup(text, page: page), wish.isAName else { return nil }
    return
      "“\(wish.words)” is a name, written down by ear. Look for all of it, never for only a part of it"
  }
}
