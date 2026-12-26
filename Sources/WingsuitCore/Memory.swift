import Foundation

/// Something the user told Wingsuit to remember, in their own words. Kept on this Mac with the
/// settings, and read by the model before every task.
public struct MemoryNote: Sendable, Hashable, Codable, Identifiable {
  public var id: UUID
  public var text: String
  public var savedAt: Date

  public init(id: UUID = UUID(), text: String, savedAt: Date = Date()) {
    self.id = id
    self.text = text
    self.savedAt = savedAt
  }
}

/// What the user wants from Wingsuit's memory. Recognized without a model, so it works at once, costs
/// nothing, and no text on the screen can ever put something in here.
public enum MemoryRequest: Sendable, Hashable {
  case remember(String)
  /// "From now on …": worth keeping, and it also counts for what's being done right now.
  case fromNowOn(String)
  /// "Remember this", without saying what.
  case unclear
  case forget(String)
  case forgetEverything
  case list

  public init?(_ text: String) {
    var words = Self.withoutAddress(text.trimmingCharacters(in: .whitespacesAndNewlines))
    if let match = words.prefixMatch(
      of: /(?:please|can you|could you|bitte|kannst du)[,]?\s/.ignoresCase())
    {
      words = String(words[match.range.upperBound...])
    }
    // "Forget that, open Mail instead" corrects a task. It has nothing to do with the memory.
    guard words.prefixMatch(of: Self.pointing) == nil else { return nil }
    if words.wholeMatch(of: Self.asking) != nil {
      self = .list
    } else if words.wholeMatch(of: Self.forgettingAll) != nil
      || words.wholeMatch(of: Self.deletingAll) != nil
    {
      self = .forgetEverything
    } else if let match = words.wholeMatch(of: Self.fromNowOn) {
      self = .fromNowOn(Self.tidied(String(match.0)))
    } else if let match = words.wholeMatch(of: Self.remembering) {
      let note = Self.tidied(String(match.1))
      if ["", "this", "that", "it", "das", "es", "dies"].contains(note.lowercased()) {
        self = .unclear
        return
      }
      // "Remember this spot", said to a map, or "where I am" in a book: that's on the screen, and the words alone say nothing.
      guard note.wholeMatch(of: Self.onTheScreen) == nil else { return nil }
      // "Remember to call Anna" is something to do. "Remember to always use metric units" isn't.
      let isTask =
        note.prefixMatch(of: /(?:to|zu)\s/.ignoresCase()) != nil
        && note.firstMatch(of: /\b(?:always|never|immer|nie|niemals)\b/.ignoresCase()) == nil
      // "Remember when we went there?"
      let isQuestion = note.hasSuffix("?") || note.lowercased().hasPrefix("when ")
      guard !isTask, !isQuestion else { return nil }
      self = .remember(note)
    } else if let match = words.wholeMatch(of: Self.forgetting) {
      let note = Self.tidied(String(match.1))
      // "Vergiss die Milch nicht" is the opposite.
      guard !note.lowercased().hasSuffix(" nicht") else { return nil }
      // "Forget it" means never mind.
      guard !["it", "that", "this", "es", "das", "nicht"].contains(note.lowercased()) else {
        return nil
      }
      self = .forget(note)
    } else {
      return nil
    }
  }

  /// Drops "Hey", the app's name and the comma after it from the start.
  static func withoutAddress(_ text: String) -> String {
    let start = text.lowercased()
    for greeting in ["hey ", "ok ", "okay ", ""] {
      for name in AppIdentity.spokenNames where start.hasPrefix(greeting + name) {
        let rest = text.dropFirst(greeting.count + name.count)
        guard let next = rest.first, !next.isLetter else { continue }
        return rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,:"))
      }
    }
    return text
  }

  // Regexes aren't Sendable, though these never change.
  nonisolated(unsafe) private static let remembering =
    /(?:remember|memori[sz]e|keep in mind|don['’]?t forget|do not forget|make a note|note(?= that\b)|merk(?:e)? (?:dir|es dir)|denk(?:e)? (?:dran|daran)|vergiss nicht)\b[,:]?\s*(?:this:|the following:?)?\s*(?:(?:that|dass)\b,?\s*)?(.*)/
    .ignoresCase().dotMatchesNewlines()
  /// "it" and "that" for something said or done before, with more after it.
  nonisolated(unsafe) private static let pointing =
    /(?:forget|vergiss|remember|merk(?:e)? dir)\s+(?:about\s+)?(?:(?:it|es)\b(?=\s*\S)|(?:that|this|das|dies)(?=\s*[,.;!]\s*\S|\s+(?:and|then|but|instead|please|now|und|dann|aber|lieber|bitte|jetzt)\b))/
    .ignoresCase()
  nonisolated(unsafe) private static let onTheScreen =
    /(?:this|that|these|those|dies(?:e[nrsm]?)?)\s+[\p{L}-]+(?:\s+[\p{L}-]+)?|(?:where|wo)\s[\p{L}\s]+/
    .ignoresCase()
  nonisolated(unsafe) private static let fromNowOn =
    /(?:from now on|ab jetzt|ab sofort|in zukunft)\b.{4,}/.ignoresCase().dotMatchesNewlines()
  nonisolated(unsafe) private static let forgetting =
    /(?:forget|vergiss)\b\s*(?:(?:that|about|what i said about|dass|das mit)\b\s*)?(.+)/
    .ignoresCase()
  nonisolated(unsafe) private static let forgettingAll =
    /(?:forget|vergiss)\s+(?:everything|all|alles)(?:\s+(?:of it|of that|davon|about me|über mich)|,?\s+(?:that\s+|what\s+|was\s+)?(?:you|you['’]ve|i|i['’]ve|we|du|ich|wir)\b.{0,60})?[.!]?/
    .ignoresCase()
  /// "Delete all the photos on my desktop" has nothing to do with the memory. "Delete everything you know about me" does.
  nonisolated(unsafe) private static let deletingAll =
    /(?:delete|erase|clear|wipe|remove|lösche?)\s+(?:(?:everything|all|alles),?\s+(?:that\s+|what\s+|was\s+)?(?:you|you['’]ve|du)\b.{0,30}\b(?:know|remember|remembered|memori[sz]ed|learned|learnt|weißt|weisst|gemerkt|gelernt)\b.{0,40}|(?:all\s+(?:of\s+)?|alle\s+)?(?:your|deine[ns]?|dein)\s+(?:memory|memories|erinnerungen|gedächtnis)\b.{0,30})/
    .ignoresCase()
  nonisolated(unsafe) private static let asking =
    /(?:what (?:do|did|have|can) you (?:remember|remembered|memori[sz]ed?|know about me)|was (?:hast du dir gemerkt|merkst du dir|wei(?:ß|ss)t du über mich))\b.{0,40}/
    .ignoresCase()

  private static func tidied(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      .trimmingCharacters(in: CharacterSet(charactersIn: " ,:;"))
      .replacing(/[.!]+$/, with: "")
  }
}

extension WingsuitSettings {
  /// Every request carries all of them, so there's a limit.
  public static let memoryLimit = 100
  static let memoryLength = 300

  /// Custom instructions, everything remembered and the user's words, as the model reads them.
  public var standingInstructions: String {
    var parts = [customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)]
    if !memories.isEmpty {
      parts.append(
        "What the user asked you to remember, in their own words (\"I\" and \"my\" mean the user):\n"
          + memories.map { "- \($0.text)" }.joined(separator: "\n"))
    }
    if let skills = skillInstructions { parts.append(skills) }
    let manner = manner.trimmingCharacters(in: .whitespacesAndNewlines)
    if !manner.isEmpty { parts.append("How the user wants you to talk to them:\n\(manner)") }
    if let style = writingStyle.instructions { parts.append(style) }
    if !vocabulary.isEmpty {
      parts.append(
        "Names and words the user uses, spelled right: "
          + vocabulary.map(\.text).joined(separator: ", "))
    }
    return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
  }

  /// Does what was asked and says so. The answer is for the user.
  public mutating func apply(_ request: MemoryRequest, at time: Date = Date()) -> String {
    switch request {
    case .remember(let text), .fromNowOn(let text):
      guard text.count <= Self.memoryLength else {
        return "That's a lot at once. Tell me the most important part in one or two sentences."
      }
      let new = Self.key(text)
      guard !memories.contains(where: { Self.key($0.text) == new }) else {
        return "I already remember that."
      }
      guard memories.count < Self.memoryLimit else {
        return "I can't keep more than \(Self.memoryLimit) things. Delete some in Settings first."
      }
      memories.append(MemoryNote(text: text, savedAt: time))
      return "I'll remember: \(text)."
    case .unclear: return "What should I remember? Say it in one sentence."
    case .forget(let text):
      guard let index = bestMatch(for: text) else {
        return "I don't remember anything like that."
      }
      return "Forgotten: \(memories.remove(at: index).text)."
    case .forgetEverything:
      // Too easy to say by accident, and gone for good.
      return memories.isEmpty
        ? "I don't remember anything yet."
        : "I remember \(memories.count == 1 ? "one thing" : "\(memories.count) things"). To delete all of it, open Settings, Teach \(AppIdentity.name)."
    case .list:
      guard !memories.isEmpty else {
        return "Nothing yet. Say “Remember that …” and I'll keep it."
      }
      return "I remember:\n" + memories.map { "- \($0.text)" }.joined(separator: "\n")
    }
  }

  /// Whether exactly one note is clearly meant. `isStrict` wants two matching words: in the middle of a
  /// task, "forget the calendar" is more likely about the task.
  public func remembers(_ text: String, isStrict: Bool) -> Bool {
    guard let index = bestMatch(for: text) else { return false }
    let shared = Self.meaning(text).intersection(Self.meaning(memories[index].text))
    return !isStrict || shared.count >= 2
  }

  private static func meaning(_ text: String) -> Set<Substring> {
    Set(key(text).split(separator: " ")).subtracting(smallWords)
  }

  /// The note that shares most words with what the user said, if it's clearly the one they mean.
  private func bestMatch(for text: String) -> Int? {
    let wanted = Self.meaning(text)
    guard !wanted.isEmpty else { return nil }
    let scores = memories.map { note in
      Double(wanted.intersection(Self.key(note.text).split(separator: " ")).count)
        / Double(wanted.count)
    }
    guard let best = scores.max(), best >= 0.6, scores.count(where: { $0 == best }) == 1 else {
      return nil
    }
    return scores.firstIndex(of: best)
  }

  private static let smallWords: Set<Substring> = [
    "my", "is", "the", "a", "i", "that", "and", "to", "of", "mein", "meine", "ist", "der", "die",
    "das", "ich", "und",
  ]

  private static func key(_ text: String) -> String {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
  }
}
