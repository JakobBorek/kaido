import Foundation

/// Whether words are meant for somebody who does things: an order, a wish or a question. "The blue lamp was" isn't, and nobody wants the
/// app to look for blue lamps because somebody in the room has said that.
public enum OrderWords {
  public static func isOne(_ text: String) -> Bool { start(in: text) != nil }

  /// "Yes", "no", "approve": short, and all the same it decides something.
  public static func isAnswer(_ text: String) -> Bool {
    let words = text.lowercased().split { !$0.isLetter }.map(String.init)
      .filter { !QuitWish.isTheApp($0) && !["please", "bitte"].contains($0) }
    return words.count <= 2 && words.contains { answers.contains($0) }
  }
  private static let answers: Set = [
    "yes", "yeah", "yep", "yup", "sure", "okay", "ok", "no", "nope", "nah", "approve", "approved",
    "allow", "confirm", "cancel", "decline", "right", "correct", "exactly", "ja", "jo", "klar",
    "nein", "nee", "genau", "richtig", "passt", "abbrechen", "sim", "não",
  ]

  /// Where the first order begins: "you idiot, can you open Safari" is "can you open Safari".
  public static func start(in text: String) -> String.Index? {
    var clause: [(word: String, index: String.Index)] = []
    func order() -> String.Index? {
      var words = clause[...]
      while let first = words.first,
        courtesies.contains(first.word) || QuitWish.isTheApp(first.word)
      {
        words = words.dropFirst()
      }
      guard let first = words.first else { return nil }
      if verbs.contains(first.word) || questions.contains(first.word) { return first.index }
      let plain = words.prefix(5).map(\.word).joined(separator: " ")
      return wishes.contains { plain == $0 || plain.hasPrefix($0 + " ") } ? first.index : nil
    }
    for part in text.split(whereSeparator: \.isWhitespace) {
      let word = part.lowercased().replacing("’", with: "'")
        .trimmingCharacters(in: .punctuationCharacters)
      if !word.isEmpty { clause.append((word, part.startIndex)) }
      if part.last.map({ ".,;:!?".contains($0) }) ?? false {
        if let found = order() { return found }
        clause = []
      }
    }
    return order()
  }

  private static let courtesies: Set = [
    "hey", "hi", "hello", "ok", "okay", "no", "nope", "yes", "yeah", "so", "and", "then", "now",
    "please", "just", "actually", "well", "um", "uh", "oh", "also", "maybe", "alright", "right",
    "wait", "sorry", "but", "instead", "quickly", "bro", "dude", "after", "that", "afterwards",
    "next", "finally", "first", "ja", "nein", "bitte", "jetzt", "dann", "und", "also", "mal", "ok",
    "danach", "anschließend", "außerdem", "zuerst",
  ]
  private static let verbs: Set = [
    "open", "launch", "start", "play", "pause", "resume", "continue", "skip", "stop", "mute",
    "unmute", "search", "find", "look", "show", "go", "click", "tap", "press", "select", "choose",
    "type", "write", "send", "reply", "answer", "text", "message", "email", "call", "make", "draw",
    "create", "build", "set", "turn", "raise", "lower", "increase", "decrease", "close", "quit",
    "hide", "minimize", "tell", "say", "read", "scroll", "move", "drag", "delete", "remove",
    "rename", "copy", "paste", "put", "add", "remind", "book", "order", "buy", "check", "download",
    "upload", "save", "switch", "explain", "translate", "summarize", "summarise", "pull", "bring",
    "give", "take", "change", "fix", "help", "solve", "learn", "remember", "forget", "dictate",
    "undo", "repeat", "fill", "sort", "share", "print", "zoom", "record", "watch", "listen",
    "connect", "google", "compare", "calculate", "count", "cancel", "clear", "enter", "submit",
    "update", "install", "restart", "refresh", "reload", "öffne", "starte", "spiel", "spiele",
    "such", "suche", "finde", "zeig", "zeige", "geh", "klick", "klicke", "drück", "schreib",
    "schreibe", "schick", "schicke", "mach", "mache", "stell", "stelle", "schließ", "schließe",
    "sag", "lies", "lösch", "lösche", "erinner", "erinnere", "füg", "nimm", "gib", "hilf",
    "übersetz", "übersetze", "erklär", "erkläre", "zeichne", "mal", "ruf", "antworte", "speicher",
    "lad", "lade", "abre", "toca", "procura",
  ]
  private static let questions: Set = [
    "what", "what's", "whats", "who", "who's", "when", "where", "where's", "why", "how", "which",
    "is", "are", "does", "do", "did", "can", "could", "would", "will", "should", "was", "wer",
    "wann", "wo", "warum", "wie", "welche", "welcher", "welches", "ist", "sind", "kannst",
    "könntest",
    "hast", "gibt",
  ]
  private static let wishes = [
    "i want", "i need", "i'd like", "i would like", "i wanna", "i meant", "i mean", "i said",
    "let's", "let me", "it's called", "the name is", "ich will", "ich möchte", "ich brauche",
    "ich meine", "ich meinte", "not that", "the other", "this one", "that one",
  ]
}
