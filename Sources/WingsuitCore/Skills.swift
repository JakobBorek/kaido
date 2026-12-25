import Foundation

/// Something the user taught the app to do in a certain way: instructions with a name. They're used when the user says the
/// name, or when a task is clearly what they're for. Kept on this Mac with the settings.
public struct Skill: Sendable, Hashable, Codable, Identifiable {
  public var id: UUID
  public var name: String
  public var text: String
  public var savedAt: Date

  public init(id: UUID = UUID(), name: String, text: String, savedAt: Date = Date()) {
    (self.id, self.name, self.text, self.savedAt) = (id, name, text, savedAt)
  }

  /// A name for instructions that were pasted: the one they give themselves, their heading, or their first words.
  public static func name(for text: String) -> String {
    let lines = text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if let line = lines.prefix(12).first(where: { $0.lowercased().hasPrefix("name:") }) {
      return shortened(String(line.dropFirst(5)))
    }
    if let line = lines.prefix(12).first(where: { $0.hasPrefix("#") }) {
      return shortened(String(line.drop { $0 == "#" }))
    }
    let first = lines.first { !$0.allSatisfy { $0 == "-" } } ?? ""
    return shortened(first.split(whereSeparator: \.isWhitespace).prefix(5).joined(separator: " "))
  }

  static func shortened(_ name: String) -> String {
    let edges = CharacterSet.whitespacesAndNewlines.union(
      CharacterSet(charactersIn: ".,:;!?–-“”\"'*_"))
    return String(name.trimmingCharacters(in: edges).prefix(60)).trimmingCharacters(in: edges)
  }
}

/// What the user wants with their skills, recognized without a model. No text on the screen can ever put something in here.
public enum SkillRequest: Sendable, Hashable {
  /// Without a text, it's still to come.
  case learn(name: String?, text: String)
  case add(String, to: String)
  case forget(String)
  case list

  public init?(_ text: String) {
    var words = MemoryRequest.withoutAddress(text.trimmingCharacters(in: .whitespacesAndNewlines))
    if let match = words.prefixMatch(of: Self.politeness) {
      words = String(words[match.range.upperBound...])
    }
    if words.wholeMatch(of: Self.asking) != nil {
      self = .list
    } else if let match = words.wholeMatch(of: Self.adding) {
      let (name, more) = (Skill.shortened(String(match.1)), Self.tidied(String(match.2)))
      guard !name.isEmpty, !more.isEmpty else { return nil }
      self = .add(more, to: name)
    } else if let match = words.wholeMatch(of: Self.forgetting) {
      let name = Skill.shortened(String(match.1 ?? match.2 ?? ""))
      guard !name.isEmpty else { return nil }
      self = .forget(name)
    } else if let match = words.wholeMatch(of: Self.learning) {
      self = Self.parted(String(match.1))
    } else {
      return nil
    }
  }

  /// Whether half a sentence may become one of these. Until it's over, nothing is begun.
  public static func mayBegin(_ text: String) -> Bool {
    var words = MemoryRequest.withoutAddress(text.trimmingCharacters(in: .whitespacesAndNewlines))
    if let match = words.prefixMatch(of: Self.politeness) {
      words = String(words[match.range.upperBound...])
    }
    return words.prefixMatch(of: Self.opening) != nil
  }

  /// "called Subway Surfers: swipe up when …" is a name and a text.
  private static func parted(_ rest: String) -> SkillRequest {
    var rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
    let isNamed = rest.prefixMatch(of: Self.naming)
    if let isNamed { rest = String(rest[isNamed.range.upperBound...]) }
    let mark = rest.prefixMatch(of: /[:,.;!?–-]+(?:\s+|$)/)
    let hasColon = isNamed == nil && mark != nil
    if let mark { rest = String(rest[mark.range.upperBound...]) }
    guard rest.contains(where: \.isLetter),
      !["this", "it", "that"].contains(Skill.shortened(rest).lowercased())
    else {
      return .learn(name: nil, text: "")
    }
    if rest.hasPrefix("---") || rest.hasPrefix("#") || rest.lowercased().hasPrefix("name:") {
      return .learn(name: Skill.name(for: rest), text: rest)
    }
    // The name ends with the line, the sentence, or where the explanation begins.
    let end = rest.firstMatch(of: Self.afterName)?.range
    let name = Skill.shortened(String(end.map { rest[..<$0.lowerBound] } ?? rest[...]))
    let text = end.map { tidied(String(rest[$0.upperBound...])) } ?? ""
    let isShort = name.split(whereSeparator: \.isWhitespace).count <= (isNamed == nil ? 4 : 8)
    if isShort, !text.isEmpty || isNamed != nil || hasColon && end == nil {
      return .learn(name: name, text: text)
    }
    return .learn(name: nil, text: tidied(rest))
  }

  private static func tidied(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  // Regexes aren't Sendable, though these never change.
  nonisolated(unsafe) private static let politeness =
    /(?:(?:please|can you|could you|now|so|okay|ok|i want you to|i'd like you to|bitte|kannst du)[,]?\s+)+/
    .ignoresCase()
  nonisolated(unsafe) private static let learning =
    /(?:(?:learn|save|add|create|make|remember|(?:i(?:['’]ll| will| want to| wanna|['’]m going to| would like to)? |let me )?teach (?:you|yourself)|lern(?:e)?|speicher(?:e)?|merk(?:e)? dir|erstell(?:e)?|ich (?:will |möchte )?(?:dir )?bring(?:e)? dir)\s+(?:(?:this|the following|a|an|another|one|the|diesen|den|einen|folgenden|noch einen)\s+)?(?:(?:new|neuen|neue)\s+)?|(?:new|neuer)\s+)(?:skill|fähigkeit)\b(?!s)(?! (?:to|from) (?:my|your|the) (?:cv|resume|profile|website|list))(.*)/
    .ignoresCase().dotMatchesNewlines()
  nonisolated(unsafe) private static let opening =
    /(?:learn(?: (?:this|a|an|the|another)?(?: new)?)?$|(?:let me |i want to |i['’]ll )?teach (?:you|yourself)\b|new skill\b|neuer skill\b|lern(?:e)?(?: \w+){0,2}$|(?:learn|save|add|create|make|remember|forget|delete|lern(?:e)?|speicher(?:e)?|merk(?:e)? dir)\b(?:\s+\S+){0,4}\s+skill\b)/
    .ignoresCase()
  nonisolated(unsafe) private static let naming =
    /(?:[,:]\s*)?(?:called|named|name is|with the name|for|about|on how to|on|to|how to|namens|für|über|zum|mit dem namen)\s+/
    .ignoresCase()
  nonisolated(unsafe) private static let afterName =
    /\s*(?:\n\s*|[:;.,!?–]+(?:\s+|$)|\s-\s|\s(?=(?:where|which|that|so that|whenever|when you|when i|it goes|it works|you should|wo du|wenn du|bei dem)\b))/
    .ignoresCase()
  nonisolated(unsafe) private static let adding =
    /(?:add|append|füg(?:e)?)(?: this| that| das)? (?:to|zu|zum) (?:the |my |your |dem |meinem )?(.{1,60}?)[ -]?skill[,:.]?\s+(.+)/
    .ignoresCase().dotMatchesNewlines()
  nonisolated(unsafe) private static let forgetting =
    /(?:forget|delete|remove|vergiss|lösche)\s+(?:(?:the|my|your|den|die|meinen)\s+)?(?:skill\s+(?:called\s+|named\s+)?(.{1,60})|(.{1,60}?)[ -]skill)[.!]?/
    .ignoresCase()
  nonisolated(unsafe) private static let asking =
    /(?:(?:what|which|welche|was für) (?:are )?(?:your |my )?(?:skills|fähigkeiten)(?: (?:do|did|have|can|are|hast|kennst|kannst)\b.{0,40})?|(?:show|list|tell)(?: me)?(?: all)?(?: of)?(?: my| your| the)? skills|zeig(?:e)?(?: mir)?(?: alle| meine| deine)? skills)[.?!]?/
    .ignoresCase()
}

extension WingsuitSettings {
  public static let skillLimit = 50
  /// A long page. What's longer rarely gets followed.
  public static let skillLength = 8000
  /// So much of them comes along with every task. Of the others only the names do, until one is needed.
  static let skillsAlwaysSent = 6000

  /// Does what was asked and says so. Nil when it's about no skill there is, so it's probably something else.
  public mutating func apply(_ request: SkillRequest, at time: Date = Date()) -> String? {
    switch request {
    case .learn(let name, let text):
      guard !text.isEmpty else { return Self.askForSkill(name) }
      guard text.count <= Self.skillLength else {
        return
          "That's too long for one skill. Keep it under \(Self.skillLength.formatted()) characters, or make two of it."
      }
      let name = name.flatMap { $0.isEmpty ? nil : $0 } ?? Skill.name(for: text)
      if let index = skills.firstIndex(where: { Self.plain($0.name) == Self.plain(name) }) {
        (skills[index].text, skills[index].savedAt) = (text, time)
        return "I've changed the skill “\(skills[index].name)”."
      }
      guard skills.count < Self.skillLimit else {
        return "I can't keep more than \(Self.skillLimit) skills. Delete one in Settings first."
      }
      skills.append(Skill(name: name, text: text, savedAt: time))
      return "Learned “\(name)”. Say “use the \(name) skill” and I'll do it that way."
    case .add(let more, let name):
      guard let index = skill(called: name) else { return nil }
      guard skills[index].text.count + more.count < Self.skillLength else {
        return "“\(skills[index].name)” is as long as a skill can be."
      }
      skills[index].text += "\n" + more
      skills[index].savedAt = time
      return "Added to “\(skills[index].name)”."
    case .forget(let name):
      guard let index = skill(called: name) else { return nil }
      return "Forgotten: the skill “\(skills.remove(at: index).name)”."
    case .list:
      guard !skills.isEmpty else {
        return "None yet. Say “Learn a new skill called …” and tell me how it goes."
      }
      return "I know these skills:\n" + skills.map { "- \($0.name)" }.joined(separator: "\n")
    }
  }

  private static let skillQuestion = "Tell me how it goes, or paste it."
  static func askForSkill(_ name: String?) -> String {
    (name.map { "“\($0)”, got it. " } ?? "A new skill, great. ") + skillQuestion
  }
  /// Whether an answer asks for the text of a skill, so whoever explains it may take their time.
  public static func asksForSkill(_ answer: String) -> Bool { answer.hasSuffix(skillQuestion) }

  /// The skills a request is about: those it names, or with "use that skill" the latest one.
  public func skills(for request: String) -> [Skill] {
    guard !skills.isEmpty else { return [] }
    let said = Self.plain(request).split(separator: " ").map(String.init)
    let named = skills.filter { skill in
      let name = Self.plain(skill.name).split(separator: " ").map(String.init)
      guard !name.isEmpty, name.count <= said.count else { return false }
      return (0...(said.count - name.count)).contains { start in
        zip(said[start...], name).allSatisfy { Self.isSame($0, $1) }
      }
    }
    if !named.isEmpty { return named }
    guard
      Self.plain(request).contains(
        /\b(?:this|that|the|your|my|new|last|den|diesen|deinen) (?:new |last |neuen )?skill\b/)
    else { return [] }
    return skills.max { $0.savedAt < $1.savedAt }.map { [$0] } ?? []
  }

  /// What the model reads in addition, when the user names a skill. Nil when none is meant.
  public func skillNote(for request: String) -> String? {
    let meant = skills(for: request)
    guard !meant.isEmpty else { return nil }
    let sent = Set(skillsSentAlways.map(\.id))
    return meant.map { skill in
      // "Open my mail" names a skill called "Mail" only by accident.
      let isClear = Self.plain(request).contains("skill") || Self.plain(skill.name).contains(" ")
      let start =
        isClear
        ? "the user wants the skill “\(skill.name)” used for this. Follow it"
        : "the user may mean the skill “\(skill.name)”. If it fits, follow it"
      return sent.contains(skill.id)
        ? "\(start): it's among their skills in your instructions" : "\(start):\n\(skill.text)"
    }.joined(separator: "\n\n")
  }

  /// Part of the instructions of every task.
  var skillInstructions: String? {
    guard !skills.isEmpty else { return nil }
    let sent = skillsSentAlways
    let others = skills.filter { skill in !sent.contains { $0.id == skill.id } }
    var text =
      "Skills the user taught you. When they name one, or the task is clearly what one is for, do it the way it says:"
    text += sent.map { "\n\n<skill name=\"\($0.name)\">\n\($0.text)\n</skill>" }.joined()
    if !others.isEmpty {
      text +=
        "\n\nThere are more, whose text you get when the user names them: "
        + others.map(\.name).joined(separator: ", ")
    }
    return text
  }

  private var skillsSentAlways: [Skill] {
    var left = Self.skillsAlwaysSent
    var sent: [Skill] = []
    // The short ones first: that way most of them fit.
    for skill in skills.sorted(by: { $0.text.count < $1.text.count })
    where skill.text.count <= left {
      left -= skill.text.count
      sent.append(skill)
    }
    // Always in the same order, so the model needn't read them anew.
    return skills.filter { skill in sent.contains { $0.id == skill.id } }
  }

  private func skill(called name: String) -> Int? {
    let wanted = Self.plain(name)
    if let index = skills.firstIndex(where: { Self.plain($0.name) == wanted }) { return index }
    let near = skills.indices.filter { index in
      let (a, b) = (
        Self.plain(skills[index].name).split(separator: " "), wanted.split(separator: " ")
      )
      return a.count == b.count && zip(a, b).allSatisfy { Self.isSame(String($0), String($1)) }
    }
    return near.count == 1 ? near.first : nil
  }

  /// "Surfer" and "surfers", and what the recognizer makes of a name.
  private static func isSame(_ a: String, _ b: String) -> Bool {
    a == b || a + "s" == b || a == b + "s"
      || min(a.count, b.count) >= 5 && Vocabulary.soundsLike(a, b)
  }

  private static func plain(_ text: String) -> String {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
  }
}
