import Foundation

/// "Stop", however it's said and whatever is said around it: "Kaido, stop all of that", "no wait, stop it. Can you open …". Nothing makes people
/// angrier than something that goes on after that.
public enum StopWish {
  public struct Found: Equatable, Sendable {
    /// What they want instead, said in the same breath.
    public var rest: String
    /// Something else has begun behind it, so it can't become "stop the music" any more.
    public var isCertain: Bool
  }

  /// The last one counts: whoever says it twice means it.
  public static func find(in text: String) -> Found? {
    let words = split(text)
    for index in words.indices.reversed() where verbs.contains(words[index].plain) {
      guard isAnOrder(words, at: index), let end = end(of: words, after: index) else { continue }
      let rest = end < words.count ? String(text[words[end].start...]) : ""
      return Found(rest: rest, isCertain: !rest.isEmpty)
    }
    return nil
  }

  private struct Word {
    var plain: String
    var start: String.Index
    /// A sentence or a part of one ends behind it.
    var endsClause: Bool
  }

  private static func split(_ text: String) -> [Word] {
    text.split(whereSeparator: \.isWhitespace).compactMap { part in
      let plain = part.lowercased().replacing("’", with: "'")
        .trimmingCharacters(in: .punctuationCharacters)
      guard !plain.isEmpty else { return nil }
      return Word(
        plain: plain, start: part.startIndex,
        endsClause: part.last.map { ".,;:!?–—".contains($0) } ?? false)
    }
  }

  /// "I told him to stop", "don't stop" and "the bus stop" are no orders.
  private static func isAnOrder(_ words: [Word], at index: Int) -> Bool {
    var lead: [String] = []
    var place = index - 1
    while place >= 0, !words[place].endsClause {
      lead.insert(words[place].plain, at: 0); place -= 1
    }
    // The name right in front of it is enough, whoever else is talking.
    if let last = lead.last, QuitWish.isTheApp(last) || misheard.contains(last) { return true }
    while let first = lead.first, isCalling(first) { lead.removeFirst() }
    let asking = lead.joined(separator: " ")
    return asking.isEmpty || askings.contains(asking)
      || askings.contains { asking.hasPrefix($0 + " ") && isAllCalling(asking.dropFirst($0.count)) }
  }

  private static func isAllCalling(_ words: Substring) -> Bool {
    words.split(separator: " ").allSatisfy { isCalling(String($0)) }
  }
  private static func isCalling(_ word: String) -> Bool {
    callings.contains(word) || QuitWish.isTheApp(word) || misheard.contains(word)
  }

  /// Where it's over and something else begins. Nil when it's about something: "stop the music", "stop at the first result".
  private static func end(of words: [Word], after index: Int) -> Int? {
    if words[index].endsClause { return index + 1 }
    var next = index + 1
    guard next < words.count else { return next }
    let following = words[next...].map(\.plain)
    if let object = objects.first(where: { following.starts(with: $0) }) {
      next += object.count
      // "Stop what you're doing and …" can't be about anything else. "Stop that music" is.
      if object.count > 1 || next == words.count || words[next - 1].endsClause {
        while next < words.count, ["and", "then", "und", "dann"].contains(words[next].plain) {
          next += 1
        }
        return next
      }
    }
    while next < words.count, isCalling(words[next].plain) || endings.contains(words[next].plain) {
      next += 1
      if words[next - 1].endsClause { return next }
    }
    guard next < words.count else { return next }
    return links.contains(words[next].plain) ? next : nil
  }

  private static let verbs: Set = [
    "stop", "stopp", "stops", "halt", "cancel", "abort", "abbrechen",
  ]
  /// What the recognizer makes of the name right before an order: "you kinda stop everything".
  private static let misheard: Set = ["kinda", "kind", "kindo", "kaidu", "guido", "kyoto", "cairo"]

  private static let callings: Set = [
    "hey", "hi", "ok", "okay", "no", "nope", "nah", "wait", "please", "just", "actually", "now",
    "oh", "um", "uh", "well", "so", "and", "then", "but", "bro", "bruh", "dude", "man", "yo", "god",
    "jesus", "fuck", "fucking", "fuck's", "sake", "for", "shit", "damn", "alright", "right", "hold",
    "on", "yes", "yeah", "of", "bitte", "jetzt", "mal", "doch", "endlich", "sofort", "nein", "ey",
    "also", "immediately", "seriously", "literally", "stop", "stopp",
  ]
  /// Asking somebody else for it.
  private static let askings: Set = [
    "i said", "i told you to", "i said to", "i want you to", "i need you to", "i asked you to",
    "i'd like you to", "can you", "could you", "would you", "will you", "why don't you", "you",
    "you can", "you should", "you need to", "you have to", "you must", "you gotta", "you better",
    "tell him to", "tell it to", "make it", "kannst du", "du sollst", "ich sagte", "ich hab gesagt",
    "ich habe gesagt", "du kannst",
  ]
  /// What it's doing. Longer ones first.
  private static let objects: [[String]] = [
    "what you're doing right now", "what you are doing right now", "whatever you're doing",
    "whatever you are doing", "everything you're doing", "what you're doing", "what you are doing",
    "what your doing", "with what you're doing", "doing what you're doing", "doing anything",
    "doing everything", "doing whatever", "doing that", "doing this", "doing it", "doing stuff",
    "doing", "all of that", "all of this", "all of it", "all that", "all this", "all tasks",
    "with that", "with this", "with it", "that shit", "this shit", "it all", "the task",
    "this task", "that task", "the search", "everything", "that", "this", "it", "all", "working",
    "searching", "looking", "clicking", "typing", "drawing", "moving", "scrolling", "talking",
    "speaking", "thinking", "damit", "alles", "das", "was du machst", "was du gerade machst",
    "was du tust",
  ].map { $0.split(separator: " ").map(String.init) }.sorted { $0.count > $1.count }
  private static let endings: Set = [
    "already", "there", "here", "right", "away", "you", "stupid", "idiot", "thanks", "thank",
  ]
  /// The beginning of something else.
  private static let links: Set = [
    "instead", "can", "could", "open", "play", "search", "go", "show", "do", "tell", "write",
    "close", "find", "click", "look", "make", "draw", "let's", "i", "what", "how", "und", "dann",
    "öffne", "spiel", "such", "zeig", "geh", "mach", "schreib",
  ]
}
