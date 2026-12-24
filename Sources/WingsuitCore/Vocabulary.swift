import Foundation

/// A word the user taught the app: how it's written, and what speech recognition makes of it.
public struct VocabularyWord: Sendable, Hashable, Codable, Identifiable {
  public var id: UUID
  public var text: String
  /// What was heard instead, in lowercase. More than one word when a single one would be too common:
  /// "subway service" for "Subway Surfers".
  public var heardAs: [String]

  public init(id: UUID = UUID(), text: String, heardAs: [String] = []) {
    self.id = id
    self.text = text
    self.heardAs = heardAs
  }
}

/// Writes the user's words the way they want them. Speech recognition can't know names, so its text goes
/// through here before anybody sees it.
public struct Vocabulary: Sendable, Equatable {
  private struct Rule: Sendable, Equatable {
    var heard: [String]
    var text: String
  }
  private struct Name: Sendable, Equatable {
    var letters: String
    var sound: String
    var text: String
  }

  public let words: [VocabularyWord]
  private let rules: [Rule]
  private let names: [Name]

  public init(_ words: [VocabularyWord]) {
    self.words = words
    var rules: [Rule] = []
    for word in words {
      for heard in [word.text] + word.heardAs {
        let parts = Self.split(heard).map(Self.plain).filter { !$0.isEmpty }
        if !parts.isEmpty { rules.append(Rule(heard: parts, text: word.text)) }
      }
    }
    // Longer ones first. Among equals, what's written like that beats what only sounds like it.
    self.rules = rules.enumerated().sorted {
      ($0.element.heard.count, -$0.offset) > ($1.element.heard.count, -$1.offset)
    }.map(\.element)
    names = words.compactMap { word in
      let letters = Self.plain(word.text)
      guard letters.count >= 5, !word.text.contains(" ") else { return nil }
      return Name(letters: letters, sound: Self.sound(of: letters), text: word.text)
    }
  }

  /// The user's words, and the app's own name: measured, the recognizer writes "Kato", "Cato" or "Kado".
  public static func ofUser(_ settings: WingsuitSettings) -> Vocabulary {
    Vocabulary(
      settings.vocabulary + [
        VocabularyWord(text: AppIdentity.name, heardAs: AppIdentity.heardAs),
        VocabularyWord(
          text: "Hey \(AppIdentity.name)", heardAs: AppIdentity.heardAfterHey.map { "hey \($0)" }),
      ])
  }

  /// `isCommon` tells real words. They're left alone unless the user taught the app otherwise.
  public func corrected(_ text: String, sparing isCommon: (String) -> Bool = { _ in false })
    -> String
  {
    guard !rules.isEmpty else { return text }
    let words = Self.split(text)
    let plain = words.map(Self.plain)
    var result: [String] = []
    var index = 0
    outer: while index < words.count {
      for rule in rules where index + rule.heard.count <= words.count {
        let end = index + rule.heard.count
        guard Self.matches(plain[index..<end], rule.heard) else { continue }
        result.append(
          Self.dressed(rule.text, like: words[index..<end], ending: rule.heard.last ?? ""))
        index = end
        continue outer
      }
      // Heard as one word that's nearly it, or cut in two: "kaito", "kai do".
      for count in [1, 2] where index + count <= words.count {
        let letters = plain[index..<(index + count)].joined()
        guard let name = names.first(where: { Self.isNearly(letters, $0, parts: count) }),
          !plain[index..<(index + count)].allSatisfy(isCommon)
        else { continue }
        result.append(Self.dressed(name.text, like: words[index..<(index + count)], ending: ""))
        index += count
        continue outer
      }
      result.append(words[index])
      index += 1
    }
    return result.joined(separator: " ")
  }

  private static func isNearly(_ letters: String, _ name: Name, parts: Int) -> Bool {
    guard letters.count >= 4,
      letters.first.map({ sound(of: String($0)) })
        == name.letters.first.map({ sound(of: String($0)) })
    else { return false }
    if letters == name.letters { return true }
    // "Mark" isn't a misheard "Marco": a whole syllable at the end is hard to miss.
    let vowels = Set("aeiouy")
    guard letters.last.map(vowels.contains) == name.letters.last.map(vowels.contains) else {
      return false
    }
    let allowed = parts > 1 ? 1 : name.letters.count >= 8 ? 2 : 1
    return sound(of: letters) == name.sound
      && min(distance(letters, name.letters), distance(spoken(letters), spoken(name.letters)))
        <= allowed
  }

  // MARK: Learning from a correction

  /// What a corrected sentence teaches. Only parts that sound alike: whoever changes "open Safari" into "open
  /// Chrome" has changed their mind. `isCommon` tells real words, which are only learned together with
  /// their neighbour, or every "service" would become "Surfers".
  public static func lessons(
    from heard: String, to right: String, isCommon: (String) -> Bool
  ) -> [(heard: String, right: String)] {
    let old = split(heard)
    let new = split(right)
    let (a, b) = (old.map(plain), new.map(plain))
    var lessons: [(heard: String, right: String)] = []
    var (i, j) = (0, 0)
    for pair in common(a, b) + [(a.count, b.count)] {
      if pair.0 > i, pair.1 > j, pair.0 - i <= 4, pair.1 - j <= 4 {
        var (from, to) = (i, j)
        let segment = a[i..<pair.0].joined(separator: " ")
        let written = bare(new[j..<pair.1].joined(separator: " "))
        if soundsLike(segment, written) {
          if pair.0 - i == 1, isCommon(a[i]), i > 0, j > 0, a[i - 1] == b[j - 1] {
            (from, to) = (i - 1, j - 1)
          }
          lessons.append(
            (a[from..<pair.0].joined(separator: " "), bare(new[to..<pair.1].joined(separator: " ")))
          )
        }
      }
      (i, j) = (pair.0 + 1, pair.1 + 1)
    }
    return lessons
  }

  /// The part of what was heard that sounds most like `right`, if anything does.
  public static func likeliest(_ right: String, in heard: String) -> String? {
    let words = split(heard).map(plain).filter { !$0.isEmpty }
    let wanted = split(right).count
    var best: (text: String, score: Double)?
    for count in Set([max(1, wanted - 1), wanted, wanted + 1]) where count <= words.count {
      for start in 0...(words.count - count) {
        let part = words[start..<(start + count)].joined(separator: " ")
        guard part != split(right).map(plain).joined(separator: " ") else { return nil }
        guard soundsLike(part, right) else { continue }
        let (a, b) = (letters(part), letters(right))
        let score = Double(distance(a, b)) / Double(max(a.count, b.count, 1))
        if score < best?.score ?? 1 { best = (part, score) }
      }
    }
    return best?.text
  }

  /// Close enough to be the same word misheard. "Blue" and "black" aren't, nor "first" and "fourth": whoever
  /// corrects those has changed their mind.
  public static func soundsLike(_ a: String, _ b: String) -> Bool {
    let (x, y) = (letters(a), letters(b))
    let (p, q) = (sound(of: x), sound(of: y))
    guard !p.isEmpty, !q.isEmpty else { return false }
    if Double(distance(p, q)) < Double(max(p.count, q.count)) * 0.25 { return true }
    return p.first == q.first && Double(distance(x, y)) <= Double(max(x.count, y.count)) * 0.45
  }

  // MARK: Letters and sounds

  static func split(_ text: String) -> [String] {
    text.split(whereSeparator: \.isWhitespace).map(String.init)
  }

  /// Lowercase letters and digits, without accents.
  static func plain(_ word: String) -> String {
    String(
      word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        .filter { $0.isLetter || $0.isNumber })
  }

  private static func letters(_ text: String) -> String { split(text).map(plain).joined() }

  /// Without the punctuation around it.
  static func bare(_ text: String) -> String {
    text.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?\"“”„…()"))
  }

  /// Consonants by how they sound; vowels only count at the start.
  static func sound(of letters: String) -> String {
    let all = Array(letters)
    var result = ""
    for (index, letter) in all.enumerated() {
      let next = index + 1 < all.count ? all[index + 1] : " "
      let sound: Character? =
        switch letter {
        case "a", "e", "i", "o", "u", "y": index == 0 ? "a" : nil
        case "h": index == 0 ? "h" : nil
        case "c": "eiy".contains(next) ? "s" : "k"
        case "k", "q", "g": "k"
        case "d", "t": "t"
        case "b", "p": next == "h" ? "f" : "p"
        case "v", "f", "w": "f"
        case "s", "z", "x": "s"
        case "m", "n": "n"
        case "j": "s"
        default: letter
        }
      if let sound, result.last != sound { result.append(sound) }
    }
    return result
  }

  /// Letters that sound the same become the same: "Cato" and "Kado" are "kato".
  static func spoken(_ letters: String) -> String {
    var result = ""
    for letter in letters {
      let one: Character =
        switch letter {
        case "c", "q": "k"
        case "d": "t"
        case "b": "p"
        case "v", "w": "f"
        case "z", "x": "s"
        case "y", "j": "i"
        default: letter
        }
      if result.last != one { result.append(one) }
    }
    return result
  }

  static func distance(_ a: String, _ b: String) -> Int {
    let (a, b) = (Array(a), Array(b))
    var row = Array(0...b.count)
    for i in a.indices {
      var next = [i + 1]
      for j in b.indices {
        next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (a[i] == b[j] ? 0 : 1)))
      }
      row = next
    }
    return row[b.count]
  }

  /// Equal, or with an "s" for something that belongs to it.
  private static func matches(_ heard: ArraySlice<String>, _ rule: [String]) -> Bool {
    guard heard.dropLast().elementsEqual(rule.dropLast()), let last = heard.last,
      let end = rule.last
    else { return false }
    return last == end || last == end + "s" && end.count >= 4
  }

  /// Keeps the punctuation and an "'s" of the words it replaces.
  private static func dressed(_ text: String, like words: ArraySlice<String>, ending: String)
    -> String
  {
    let first = words.first ?? ""
    let last = words.last ?? ""
    let isLetter = { (c: Character) in c.isLetter || c.isNumber }
    let start = first.prefix { !isLetter($0) }
    var end = String(last.reversed().prefix { !isLetter($0) }.reversed())
    let core = last.dropLast(end.count).lowercased()
    if core.hasSuffix("'s") || core.hasSuffix("’s") {
      end = "'s" + end
    } else if !ending.isEmpty, plain(core) == ending + "s" {
      end = "s" + end
    }
    return start + text + end
  }

  /// Pairs of equal words in both, in order.
  private static func common(_ a: [String], _ b: [String]) -> [(Int, Int)] {
    var length = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in a.indices.reversed() {
      for j in b.indices.reversed() {
        length[i][j] =
          a[i] == b[j] ? length[i + 1][j + 1] + 1 : max(length[i + 1][j], length[i][j + 1])
      }
    }
    var pairs: [(Int, Int)] = []
    var (i, j) = (0, 0)
    while i < a.count, j < b.count {
      if a[i] == b[j] {
        pairs.append((i, j))
        (i, j) = (i + 1, j + 1)
      } else if length[i + 1][j] >= length[i][j + 1] {
        i += 1
      } else {
        j += 1
      }
    }
    return pairs
  }
}

/// "Learn the word Kaido", "when I say kido I mean Kaido", "no, I said Kaido", "it's spelled K-A-I-D-O".
/// Understood without a model, like `MemoryRequest`.
public enum VocabularyRequest: Sendable, Hashable {
  case learn(String)
  /// `again` is what the user said before, now with the right word, when it should be done once more.
  case correct(heard: String, right: String, again: String?)
  case forget(String)
  case list

  /// `before` is what was understood last.
  public init?(_ text: String, before: String?) {
    var words = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let match = words.prefixMatch(
      of: /(?:(?:no|nope|hey|ok|okay|please|nein|bitte|actually)[,.!]?\s+)+/.ignoresCase())
    {
      words = String(words[match.range.upperBound...])
    }
    words = Vocabulary.bare(words)
    if words.wholeMatch(of: Self.asking) != nil {
      self = .list
    } else if let match = words.wholeMatch(of: Self.forgetting) {
      self = .forget(Vocabulary.bare(String(match.1 ?? match.2 ?? "")))
    } else if let match = words.wholeMatch(of: Self.meaning) {
      let (heard, right) = (Vocabulary.bare(String(match.1)), Self.spelled(String(match.2)))
      guard !heard.isEmpty, !right.isEmpty else { return nil }
      self = .correct(heard: heard, right: right, again: nil)
    } else if let match = words.wholeMatch(of: Self.spelling) {
      let letters = Self.letters(String(match.2))
      guard let letters else { return nil }
      let named = Vocabulary.bare(String(match.1))
      if !["", "it", "it's", "its", "that", "that's", "the word", "es", "das"].contains(
        named.lowercased())
      {
        self = .correct(heard: named, right: letters, again: nil)
      } else if let before, let heard = Vocabulary.likeliest(letters, in: before) {
        self = .correct(heard: heard, right: letters, again: Self.redo(before, heard, letters))
      } else {
        self = .learn(letters)
      }
    } else if let match = words.wholeMatch(of: Self.learning) {
      let word = Self.spelled(String(match.1 ?? match.2 ?? ""))
      guard !word.isEmpty, word.count <= 60 else { return nil }
      self = .learn(word)
    } else if let before, let match = words.wholeMatch(of: Self.saying) {
      let right = Self.spelled(String(match.1))
      let wrong = match.2.map { Vocabulary.bare(String($0)) }
      guard let heard = wrong ?? Vocabulary.likeliest(right, in: before),
        Vocabulary.soundsLike(heard, right)
      else { return nil }
      self = .correct(heard: heard, right: right, again: Self.redo(before, heard, right))
    } else {
      return nil
    }
  }

  /// Whether unfinished speech could become one of these.
  public static func mayBegin(_ text: String) -> Bool {
    text.prefixMatch(of: Self.opening) != nil
  }

  private static func redo(_ before: String, _ heard: String, _ right: String) -> String? {
    let fixed = Vocabulary([VocabularyWord(text: right, heardAs: [heard])]).corrected(before)
    return fixed == before ? nil : fixed
  }

  /// "K-A-I-D-O" and "k a i d o" as a word, anything else as it is.
  private static func spelled(_ text: String) -> String { letters(text) ?? Vocabulary.bare(text) }

  private static func letters(_ text: String) -> String? {
    let parts = Vocabulary.bare(text).split { " -.,".contains($0) }
    guard parts.count >= 2, parts.allSatisfy({ $0.count == 1 && $0.first!.isLetter }) else {
      return nil
    }
    return parts.joined().lowercased().capitalized
  }

  // Regexes aren't Sendable, though these never change.
  nonisolated(unsafe) private static let opening =
    /\s*(?:(?:no|nope|hey|ok|okay|please|nein|bitte|actually)[,.!]?\s+)*(?:learn|lerne?\b|(?:remember|save|forget|unlearn) (?:the|this) (?:word|name)|when(?:ever)? i sa|if i sa|wenn ich sag|i (?:said|meant?)\b|ich (?:sagte|mein)|it['’]?s (?:spelled|spelt|written)|(?:what|which) words do you|show (?:me )?(?:my|your) (?:vocab|dict))/
    .ignoresCase()
  nonisolated(unsafe) private static let learning =
    /(?:(?:learn|remember|save|lern(?:e)?|merk(?:e)? dir) (?:the|this|a|das|den) (?:new )?(?:word|name|wort|namen)[,:]? (.+)|(?:add|put|füg(?:e)?) (?:the (?:word|name) |das wort )?(.+?) (?:to|in|into|zu|zum) (?:my |your |the |mein(?:em)? |dein(?:em)? )?(?:vocabulary|dictionary|word list|wörterbuch|vokabular|wortschatz)(?: hinzu)?)/
    .ignoresCase()
  nonisolated(unsafe) private static let meaning =
    /(?:when(?:ever)?|if|wenn) (?:i|ich) (?:say|said|sage?)[,:]? (.+?),? (?:(?:i|then i|that) means?|(?:dann )?(?:meine|mein) ich)[,:]? (.+)/
    .ignoresCase()
  nonisolated(unsafe) private static let spelling =
    /(.*?),?\s*(?:is |'s |’s |wird |schreibt man )?(?:spelled|spelt|written|geschrieben|schreibt man)[,:]? (.+)/
    .ignoresCase()
  nonisolated(unsafe) private static let saying =
    /(?:i (?:said|meant|mean)|ich (?:sagte|meinte|meine)|ich habe) (.{2,40}?)(?:,? (?:and )?(?:not|nicht) (.{2,40}?))?(?: gesagt)?/
    .ignoresCase()
  nonisolated(unsafe) private static let forgetting =
    /(?:(?:forget|unlearn|vergiss) (?:the|das) (?:word|name|wort) (.+)|(?:remove|delete|lösche|entferne) (.+?) (?:from|aus) (?:my |your |the |dem |meinem )?(?:vocabulary|dictionary|word list|wörterbuch|vokabular))/
    .ignoresCase()
  nonisolated(unsafe) private static let asking =
    /(?:what|which) words (?:do|did|have) you (?:know|learn|learned|remember)|(?:show|open|list) (?:me )?(?:my|your|the) (?:vocabulary|dictionary)|welche wörter kennst du/
    .ignoresCase()
}

extension WingsuitSettings {
  public static let vocabularyLimit = 300

  /// Adds a word, or another way it was heard.
  public mutating func teach(_ word: String, heardAs heard: String? = nil) {
    let word = Vocabulary.bare(word)
    guard !word.isEmpty, word.count <= 60 else { return }
    let heard = heard.map {
      Vocabulary.split($0).map(Vocabulary.plain).filter { !$0.isEmpty }.joined(separator: " ")
    }
    // Whatever it stood for before, the newest correction counts.
    if let heard {
      for index in vocabulary.indices { vocabulary[index].heardAs.removeAll { $0 == heard } }
    }
    // Learned wrong a moment ago: "Learn the word Kato" — "it's spelled K-A-I-D-O".
    if let heard {
      vocabulary.removeAll { Vocabulary.plain($0.text) == heard && heard != Vocabulary.plain(word) }
    }
    let known = vocabulary.firstIndex { $0.text.caseInsensitiveCompare(word) == .orderedSame }
    if known == nil {
      if vocabulary.count >= Self.vocabularyLimit { vocabulary.removeFirst() }
      vocabulary.append(VocabularyWord(text: word))
    }
    let index = known ?? vocabulary.count - 1
    vocabulary[index].text = word
    if let heard, !heard.isEmpty, heard != word.lowercased() {
      vocabulary[index].heardAs.append(heard)
    }
  }

  /// Does what was asked and says so. The answer is for the user.
  public mutating func applyWord(_ request: VocabularyRequest) -> String {
    switch request {
    case .learn(let word):
      teach(word)
      return "Learned: \(word). If that's written wrong, say “It's spelled …” letter by letter."
    case .correct(let heard, let right, _):
      teach(right, heardAs: heard)
      return "Got it: \(right), not \(heard)."
    case .forget(let word):
      let count = vocabulary.count
      vocabulary.removeAll { Vocabulary.plain($0.text) == Vocabulary.plain(word) }
      return vocabulary.count < count ? "Forgotten: \(word)." : "I don't know the word \(word)."
    case .list:
      guard !vocabulary.isEmpty else {
        return "None yet. Say “Learn the word …”, or click what I heard to correct it."
      }
      return "Your words: " + vocabulary.map(\.text).joined(separator: ", ") + "."
    }
  }
}
