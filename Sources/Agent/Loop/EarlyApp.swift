import WingsuitCore

/// The app a sentence is about, known long before the sentence is over. "Open Spotify and play …" brings Spotify up while the rest is still being
/// said, and so does "play … on Spotify". Whoever sees it come up knows that they've been understood. Opening an app does no harm.
struct EarlyApp {
  struct Found: Equatable {
    var name: String
    /// Nil for a website.
    var app: AppCandidate?
    /// The part of the sentence that's done with it. Empty when the app was only mentioned: "play … on Spotify" is still to be done.
    var consumed: String
  }

  var resolve: (String) -> AppCandidate?
  /// Websites that open by their name.
  var sites: [String] = []
  /// The names of all apps, to know when a longer one may be on its way.
  var apps: () -> [AppCandidate] = { [] }

  /// `before` is the reading a moment ago. A name at the very end counts when it stood there then as well, or something else may be on its way.
  /// `isOver`: they've stopped speaking for a moment, so nothing is on its way.
  func find(in text: String, before: String? = nil, isOver: Bool = false) -> Found? {
    let words = Self.split(text)
    let start = Self.beginning(of: words)
    guard start < words.count, words.allSatisfy({ !Self.doubts.contains($0.plain) }),
      !Self.questions.contains(words[start].plain)
    else { return nil }
    let last = before.flatMap { Self.split($0).last?.plain }
    func named(_ index: Int) -> (one: Found, end: Int)? {
      self.named(in: words, at: index, of: text, before: last, isOver: isOver)
    }

    // "Mach Safari auf". "Mach Safari zu" is the opposite.
    if words[start].plain == "mach" {
      guard let found = named(start + 1),
        words.indices.contains(found.end), words[found.end].plain == "auf"
      else { return nil }
      return found.one
    }
    for opener in Self.openers where words[start...].map(\.plain).starts(with: opener) {
      if let found = named(start + opener.count) {
        return found.one
      }
      break
    }
    // "Play … on Spotify", "write to Anna on WhatsApp", "open the chat with Anna in WhatsApp".
    guard Self.isVerb(at: start, in: words) || Self.openers.contains([words[start].plain]) else {
      return nil
    }
    for index in words.indices.dropFirst(start + 1) {
      // "Show me how to do that in Excel" is a question.
      if Self.questions.contains(words[index].plain) { return nil }
      guard Self.places.contains(words[index].plain) else { continue }
      if var found = named(index + 1)?.one, found.app != nil {
        found.consumed = ""
        return found
      }
    }
    return nil
  }

  // MARK: Names

  private func named(
    in words: [Word], at index: Int, of text: String, before: String?, isOver: Bool
  ) -> (one: Found, end: Int)? {
    var index = index
    while index < words.count, Self.articles.contains(words[index].plain) { index += 1 }
    guard index < words.count else { return nil }
    for count in stride(from: min(3, words.count - index), through: 1, by: -1) {
      let part = words[index..<(index + count)]
      // A comma inside is no part of a name.
      guard part.dropLast().allSatisfy({ !$0.isMarked }) else { continue }
      let name = part.map(\.plain).joined(separator: " ")
      let app = resolve(name).flatMap { $0.confidence >= 0.97 ? $0 : nil }
      guard app != nil || sites.contains(name) else { continue }
      let last = words[index + count - 1]
      let rest = words[(index + count)...]
      guard rest.isEmpty && isOver || isWhole(name, last, rest, before: before) else {
        return nil
      }
      return (Found(name: name, app: app, consumed: String(text[..<last.end])), index + count)
    }
    return nil
  }

  /// Whether that's all of the name.
  private func isWhole(_ name: String, _ last: Word, _ rest: ArraySlice<Word>, before: String?)
    -> Bool
  {
    let isEveryday = Self.everyday.contains(name)
    guard let next = rest.first else {
      // The end of a sentence, or a word that's still being said. "Notes" may go on with "from yesterday", and "Google" with "Docs".
      if last.isMarked, !isEveryday { return true }
      guard !isEveryday, !goesOn(name + " ") else { return false }
      return name.count > 4 || before == last.plain
    }
    if last.isMarked { return true }
    // "Notes from yesterday" isn't the app. "Notes and …" is.
    if isEveryday { return Self.links.contains(next.plain) }
    // "Google do…" may become "Google Docs".
    return rest.count > 1 || !goesOn(name + " " + next.plain)
  }

  private func goesOn(_ beginning: String) -> Bool {
    sites.contains { $0.count > beginning.count && $0.hasPrefix(beginning) }
      || apps().contains {
        $0.name.count > beginning.count && $0.name.lowercased().hasPrefix(beginning)
      }
  }

  // MARK: Words

  /// Where it begins behind "hey Kaido, can you please", however the name was written down.
  private static func beginning(of words: [Word]) -> Int {
    var start = 0
    while start < words.count {
      let word = words[start].plain
      let isCalled =
        QuitWish.isTheApp(word)
        || start > 0 && ["hey", "hi", "hello", "ok", "okay"].contains(words[start - 1].plain)
          && (AppIdentity.heardAfterHey.contains(word) || words[start].isMarked)
      guard isCalled || courtesies.contains(word) else { break }
      start += 1
    }
    return start
  }

  /// "Right to Anna on WhatsApp" is how "write" is read at first.
  private static func isVerb(at index: Int, in words: [Word]) -> Bool {
    if verbs.contains(words[index].plain) { return true }
    return words[index].plain == "right" && words.indices.contains(index + 1)
      && ["to", "a", "an", "him", "her", "them", "my"].contains(words[index + 1].plain)
  }

  private struct Word {
    var plain: String
    var end: String.Index
    /// A comma or a full stop follows.
    var isMarked: Bool
  }

  private static func split(_ text: String) -> [Word] {
    text.split(whereSeparator: \.isWhitespace).compactMap { word in
      let plain = word.lowercased().replacing("’", with: "'")
        .trimmingCharacters(in: .punctuationCharacters)
      guard !plain.isEmpty else { return nil }
      return Word(
        plain: plain, end: word.endIndex, isMarked: word.last.map { ",.;:!?".contains($0) } ?? false
      )
    }
  }

  private static let openers = [
    ["open", "up"], ["open"], ["launch"], ["start", "up"], ["start"], ["go", "to"], ["go", "into"],
    ["go", "on"], ["switch", "to"], ["bring", "up"], ["pull", "up"], ["show", "me"],
    ["take", "me", "to"], ["öffne"], ["starte"], ["geh", "zu"], ["geh", "auf"], ["geh", "in"],
    ["wechsle", "zu"], ["wechsel", "zu"], ["zeig", "mir"],
  ]
  private static let verbs: Set = [
    "play", "write", "send", "search", "find", "look", "check", "read", "reply", "answer",
    "message", "text", "call", "post", "add", "create", "make", "put", "save", "tell", "ask",
    "type", "spiel", "spiele", "schreib", "schreibe", "such", "suche", "schick", "schicke", "lies",
    "ruf", "leg", "trag", "speicher", "antworte",
  ]
  private static let places: Set = [
    "on", "in", "with", "using", "via", "from", "into", "to", "auf", "bei", "mit", "über", "aus",
    "ins",
  ]
  private static let articles: Set = [
    "the", "my", "a", "app", "die", "das", "den", "dem", "der", "mein", "meine", "meinen",
    "meinem", "meiner",
  ]
  private static let links: Set = [
    "and", "then", "app", "please", "now", "so", "because", "that", "saying", "und", "dann",
    "bitte", "mal", "jetzt", "damit", "dass",
  ]
  private static let courtesies: Set = Set([
    "hey", "hi", "hello", "hallo", "ok", "okay", "alright", "well", "yes", "yeah", "great", "cool",
    "so",
    "um", "uh", "please", "can", "could", "would", "will", "you", "now", "just", "also", "maybe",
    "actually", "quickly", "quick", "i", "want", "to", "let's", "lets", "and", "then", "bitte",
    "kannst", "könntest", "du", "mal", "jetzt", "schnell", "ja", "gut",
  ])
  /// Then nobody knows before the end what's wanted.
  private static let doubts: Set = [
    "don't", "dont", "not", "never", "without", "if", "unless", "instead", "close", "quit", "hide",
    "uninstall", "nicht", "nie", "kein", "keine", "ohne", "wenn", "falls", "statt", "stattdessen",
    "schließ", "schließe", "beende",
  ]
  private static let questions: Set = [
    "how", "what", "what's", "why", "when", "where", "who", "which", "is", "are", "does", "do",
    "did", "was", "wie", "warum", "wann", "wo", "wer", "welche", "welcher", "welches", "ist",
    "sind",
  ]
  /// Apps that are called like something else as well.
  private static let everyday: Set = [
    "notes", "mail", "messages", "photos", "music", "calendar", "reminders", "maps", "home",
    "books", "news", "stocks", "weather", "clock", "contacts", "preview", "podcasts", "numbers",
    "pages", "tips", "shortcuts", "terminal", "console", "tv", "games", "chess", "dictionary",
    "journal", "passwords", "phone", "settings", "timer", "word", "teams", "files", "drive",
    "notizen", "musik", "fotos", "karten", "kalender", "nachrichten", "erinnerungen", "uhr",
    "wetter", "bücher", "dateien", "einstellungen",
  ]
}
