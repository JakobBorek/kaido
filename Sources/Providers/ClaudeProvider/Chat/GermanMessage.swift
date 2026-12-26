import Foundation

/// "Schreib ihr, dass ich mich verspäte" is "Ich verspäte mich." A small model can't be trusted with German grammar, and none is needed: the
/// user has said every word, only the verb has to move and "sie" to become "du". Where that isn't certain it's nil, and the model's words stay.
enum GermanMessage {
  static func text(for wish: String) -> String? {
    guard let order = Order(wish) else { return nil }
    switch order.kind {
    case .told: return sentence(order.clause, to: order.who).map { capitalized($0) + "." }
    case .asked: return question(order.clause, to: order.who).map { capitalized($0) + "?" }
    case .ordered: return command(order.clause, to: order.who).map { capitalized($0) + "." }
    case .plain: return plain(order.clause, to: order.who).map { capitalized($0) + "." }
    }
  }

  // MARK: Who gets it, and what

  enum Who { case her, him, several }
  enum Kind { case told, asked, ordered, plain }

  struct Order {
    var kind: Kind
    var who: Who
    var clause: [String]

    init?(_ wish: String) {
      var words = wish.replacing("’", with: "'").replacing("\n", with: " ")
      words = words.replacing(#/^\s*In [\w ]{2,20}: /#, with: "")
      words = words.replacing(
        #/^\s*(?:(?:hey|hi|okay|ok|äh|ähm|so|bitte|kaido|jetzt|du|und)[, ]+)*/#.ignoresCase(),
        with: "")
      for tail in tails { words = words.replacing(tail, with: "") }
      words = words.replacing(#/(?:[\s,.!?]|\sbitte)+$/#.ignoresCase(), with: "")
      // "Öffne WhatsApp und schreib Leyla, dass …"
      if let later = words.firstMatch(
        of:
          #/^(?!schreib|sag|frag|antworte|gib|richte|lass|teil|kannst|könntest|würdest).*? (?:und|dann) (?:(?:bitte|dann) )?(?=(?:schreibe?|sage?|frage?|antworte) )/#
          .ignoresCase())
      {
        words.removeSubrange(later.range)
      }
      guard
        let start = words.prefixMatch(
          of:
            #/(schreibe?|sage?|antworte|richte|gib|lass|teile?|frage?|(?:kannst|könntest|würdest) du)(?: (?:mal|bitte|kurz|schnell))* /#
            .ignoresCase())
      else { return nil }
      let verb = start.1.lowercased()
      let rest = String(words[start.range.upperBound...])
      let asks =
        verb.hasPrefix("frag") || rest.contains(#/\b(?:fragen|und frage?)\b/#.ignoresCase())

      if asks, let found = rest.firstMatch(of: questionWord) {
        self.init(.asked, to: rest[..<found.range.lowerBound], rest[found.1.startIndex...])
      } else if let found = rest.firstMatch(
        of: #/[, :]+(?:dass|das(?= (?:ich|wir|es|er|sie) )) /#.ignoresCase())
      {
        self.init(.told, to: rest[..<found.range.lowerBound], rest[found.range.upperBound...])
        // "dass sie mich anrufen soll" is an order, as "sie soll mich anrufen" is.
        if let last = clause.last?.lowercased(), last == "soll", isThem(clause.first) {
          (kind, clause) = (.ordered, Array(clause.dropFirst().dropLast()))
        }
      } else if let found = rest.firstMatch(
        of: #/[, :]+(?:sie|er) soll (?:bitte |mal )*/#.ignoresCase())
      {
        self.init(.ordered, to: rest[..<found.range.lowerBound], rest[found.range.upperBound...])
      } else if !asks,
        let found = rest.firstMatch(
          of:
            #/[, :]+(?=(?:ich|wir|es|sie|er|alles|der|die|das|mein|meine|unser|unsere|morgen|heute) \S+)/#
            .ignoresCase())
          ?? rest.firstMatch(of: #/[,:]\s+(?=\p{Lu}\w+ (?:war|wird|kann|muss|will|\w+t) )/#)
      {
        self.init(.plain, to: rest[..<found.range.lowerBound], rest[found.range.upperBound...])
      } else {
        return nil
      }
    }

    private init?(_ kind: Kind, to person: Substring, _ clause: Substring) {
      let fillers: Set = [
        "mal", "bitte", "kurz", "schnell", "bescheid", "aus", "mit", "wissen", "schreiben", "sagen",
        "fragen", "eine", "nachricht", "und", "frag", "frage", "auf", "in", "bei", "whatsapp",
        "slack", "nachrichten", "gleich", "noch", "die", "mail", "von", "antworten", "ausrichten",
      ]
      let all = person.split(whereSeparator: { " ,:".contains($0) }).map(String.init)
      guard let first = all.first?.lowercased(), !["mir", "uns", "mich", "dir"].contains(first)
      else {
        return nil
      }
      if ["ihnen", "allen", "beiden", "den"].contains(first)
        || all.indices.contains(where: {
          $0 > 0 && all[$0].lowercased() == "und" && all.indices.contains($0 + 1)
            && !fillers.contains(all[$0 + 1].lowercased())
        })
      {
        who = .several
      } else if ["ihr", "der", "meiner", "unserer", "deiner", "einer"].contains(first) {
        who = .her
      } else if ["ihm", "dem", "meinem", "unserem", "deinem", "einem"].contains(first) {
        who = .him
      } else if let name = all.first(where: { !fillers.contains($0.lowercased()) }) {
        // Only a guess. Where "er" is said about somebody who looks like a "sie", it's about a third person, and the model decides.
        who = name.lowercased().contains(#/(?:a|e|i|y|ah|in|th|ild|run|gard|traud)$/#) ? .her : .him
      } else {
        return nil
      }
      self.kind = kind
      self.clause = clause.split(separator: " ").map(String.init)
      guard self.clause.count > 1 else { return nil }
    }
  }

  /// What's said to the app after the message: whether it should be sent.
  private static var tails: [Regex<Substring>] {
    [
      #/[,.]?\s*(?:und |aber |dann |bitte )*(?:schicke?|sende?) (?:es|das|sie|die nachricht)(?: \w+){0,3} ab\b.*$/#
        .ignoresCase(),
      #/[,.]?\s*(?:aber |und )*(?:bitte )?(?:noch )?nicht (?:abschicken|senden|schicken|absenden)\b.*$/#
        .ignoresCase(),
      #/[,.]?\s*(?:aber |bitte )*(?:nur (?:auf)?schreiben|nur tippen|abschicken|als entwurf)\b.*$/#
        .ignoresCase(),
      #/[,.]?\s*(?:aber )?ich (?:will|möchte) (?:es|das|sie) (?:erst|vorher|noch)\b.*$/#
        .ignoresCase(),
    ]
  }

  private static var questionWord: Regex<(Substring, Substring)> {
    #/(?:^|[ ,:]+)(ob|um wie viel uhr|(?:bis|seit|ab) wann|(?:mit|von|zu|bei) wem|(?:für|an|auf) wen|wann|wohin|woher|wo|was|wie|warum|wieso|weshalb|wer|wen|wem|welche[rsmn]?)(?= )/#
      .ignoresCase()
  }

  // MARK: Sentences

  /// "ich mich um zehn Minuten verspäte": what stands first stays, the verb comes second.
  static func sentence(_ clause: [String], to who: Who) -> String? {
    var parts = split(clause)
    guard !parts.isEmpty else { return nil }
    var out = [String]()
    var hasNoun = false
    for (index, var part) in parts.enumerated() {
      if index > 0, hasNoun, part.words.contains(where: { isAboutSomebody($0) }) { return nil }
      hasNoun = hasNoun || part.words.contains { isNoun($0) }
      if part.stays {
        guard let words = turned(part.words, to: who, verbAt: part.words.count - 1) else {
          return nil
        }
        out.append(part.joint + words.joined(separator: " "))
        continue
      }
      if part.words.first?.lowercased() == "dass" { part.words.removeFirst() }
      // "und die Getränke mitbringe" is still about "ich", "und die Kinder schlafen" isn't.
      let isWithoutSubject =
        index > 0 && !startsWithPronoun(part.words)
        && part.words.last.map { isFinite($0, of: clause[0]) } == true
        && (!startsWithSubject(part.words) || !isFinite(part.words.last ?? "", of: part.words[0]))
      guard let last = part.words.last,
        isFinite(last, of: (isWithoutSubject ? clause : part.words).first ?? ""),
        let words = turned(part.words, to: who, verbAt: part.words.count - 1), let verb = words.last
      else { return nil }
      let (end, core) = parted(verb)
      let middle = Array(words.dropLast())
      let front = isWithoutSubject ? 0 : lengthOfFirst(middle)
      guard front > 0 || isWithoutSubject else { return nil }
      out.append(
        part.joint
          + (Array(middle[..<front]) + [core] + Array(middle[front...]) + (end.map { [$0] } ?? []))
          .joined(separator: " "))
    }
    parts.removeAll()
    return out.joined()
  }

  /// "ob sie Brot mitbringen kann": the verb goes first, or right after the question word.
  static func question(_ clause: [String], to who: Who) -> String? {
    // "ob er Lust hat, ins Kino zu gehen": what comes after the comma stays.
    if let comma = clause.firstIndex(where: { $0.hasSuffix(",") }) {
      let start = Array(clause[..<comma]) + [String(clause[comma].dropLast())]
      guard comma > 1, let first = question(start, to: who),
        let rest = turned(Array(clause[(comma + 1)...]), to: who, verbAt: clause.count - comma - 2),
        !rest.contains(where: { $0.hasSuffix(",") })
      else { return nil }
      return first + ", " + rest.joined(separator: " ")
    }
    guard let last = clause.last, !isNoun(last) else { return nil }
    let front = lengthOfQuestionWord(clause)
    let body = Array(clause[front...])
    let isWho = body.count == 1 || !startsWithSubject(body)
    guard !body.isEmpty, isFinite(last, of: isWho ? "wer" : body[0]),
      let words = turned(body, to: who, verbAt: body.count - 1), let verb = words.last
    else { return nil }
    let (end, core) = parted(verb)
    let start = clause[0].lowercased() == "ob" ? [] : Array(clause[..<front])
    return (start + [core] + words.dropLast() + (end.map { [$0] } ?? [])).joined(separator: " ")
  }

  /// "sich beeilen", which they should do: "Beeil dich."
  static func command(_ clause: [String], to who: Who) -> String? {
    guard who != .several, let last = clause.last?.lowercased(), last.hasSuffix("n"),
      !isNoun(clause.last!),
      !clause.contains(where: { $0.hasSuffix(",") })
    else { return nil }
    let (end, core) = parted(last)
    guard let order = imperative(core) else { return nil }
    let isForThem = isDative(last, in: clause)
    let words = clause.dropLast().map { word in
      word.lowercased() == "sich" ? (isForThem ? "dir" : "dich") : word
    }
    guard let turnedWords = turned(words, to: who, verbAt: nil) else { return nil }
    return ([order] + turnedWords + (end.map { [$0] } ?? [])).joined(separator: " ")
  }

  /// "ich hol sie um acht ab": it's a sentence already.
  static func plain(_ clause: [String], to who: Who) -> String? {
    let isAboutThem = isThem(clause.first)
    guard
      !clause.contains(where: { $0.hasSuffix(",") }) || !clause.contains(where: isAboutSomebody),
      !isAboutThem || clause.count > 2,
      let words = turned(clause, to: who, verbAt: isAboutThem ? 1 : nil)
    else { return nil }
    return words.joined(separator: " ")
  }

  // MARK: Parts of a sentence

  private struct Part {
    var joint: String
    var words: [String]
    /// "…, weil ich krank bin" is as it should be.
    var stays = false
  }

  /// "ich um neun losfahre und die Getränke mitbringe" are two, "ich Brot und Milch mitbringe" is one.
  private static func split(_ clause: [String]) -> [Part] {
    var parts = [Part(joint: "", words: [])]
    let subject = clause.first ?? ""
    let staying: Set = [
      "weil", "wenn", "falls", "damit", "sobald", "obwohl", "bevor", "nachdem", "dass", "ob",
      "wann",
      "wo", "wie", "was", "wer", "warum", "um", "ohne", "als",
    ]
    for (index, word) in clause.enumerated() {
      let next = clause.indices.contains(index + 1) ? clause[index + 1] : ""
      let isAfterComma = index > 0 && clause[index - 1].hasSuffix(",")
      // After a comma comes a clause that stays as it is, or something nobody has thought of here.
      if isAfterComma, !staying.contains(word.lowercased()) || parts[parts.count - 1].stays {
        return []
      }
      let now = parts[parts.count - 1].words
      let isWhole = now.last.map { isFinite($0, of: subject) && !isNoun($0) } ?? false
      if ["und", "aber", "oder"].contains(word.lowercased()), isWhole, !next.isEmpty,
        clause.last.map({ isFinite($0, of: subject) || isFinite($0, of: next) }) == true
      {
        parts.append(Part(joint: " \(word.lowercased()) ", words: []))
      } else if isAfterComma || ["weil", "wenn", "falls", "obwohl"].contains(word.lowercased()),
        isWhole, index > 1
      {
        parts.append(Part(joint: ", ", words: [word], stays: true))
      } else {
        let bare = word.hasSuffix(",") ? String(word.dropLast()) : word
        parts[parts.count - 1].words.append(bare)
      }
    }
    return parts.contains { $0.words.isEmpty } ? [] : parts
  }

  private static func startsWithPronoun(_ words: [String]) -> Bool {
    ["ich", "wir", "er", "sie", "es", "man", "alles", "dass"].contains(
      words.first?.lowercased() ?? "")
  }

  private static func startsWithSubject(_ words: [String]) -> Bool {
    guard let first = words.first?.lowercased() else { return false }
    return pronouns.contains(first) || first == "dass" || isNoun(words[0])
      || (determiners.contains(first) && words.dropFirst().prefix(3).contains { isNoun($0) })
  }

  /// How many words stand before the verb: "ich", "der Termin", "am Montag", "Tom und Anna".
  private static func lengthOfFirst(_ words: [String]) -> Int {
    guard let first = words.first?.lowercased() else { return 0 }
    if determiners.contains(first) || prepositions.contains(first) {
      if let noun = words.firstIndex(where: { isNoun($0) }), noun < 4 { return noun + 1 }
      return pronouns.contains(first) ? 1 : min(2, words.count)
    }
    if isNoun(words[0]), words.count > 2, words[1].lowercased() == "und", isNoun(words[2]) {
      return 3
    }
    return 1
  }

  private static func lengthOfQuestionWord(_ words: [String]) -> Int {
    let all = words.map { $0.lowercased() }
    if all.starts(with: ["um", "wie", "viel", "uhr"]) { return 4 }
    if ["bis", "seit", "ab", "mit", "von", "zu", "bei", "für", "an", "auf"].contains(all[0]) {
      return 2
    }
    if all[0].hasPrefix("welche"), words.count > 2 { return isNoun(words[1]) ? 2 : 1 }
    if all[0] == "wie", words.count > 2 {
      if ["viel", "viele"].contains(all[1]) { return isNoun(words[2]) ? 3 : 2 }
      if ["lange", "oft", "weit", "spät", "teuer", "groß", "alt", "gut", "schnell"].contains(all[1])
      {
        return 2
      }
    }
    return 1
  }

  // MARK: From "sie" to "du"

  /// The words as they're said to them. `verbAt`: the verb, which changes when they're the one who does it.
  private static func turned(_ words: [String], to who: Who, verbAt: Int?) -> [String]? {
    var words = words
    let start =
      ["weil", "wenn", "falls", "damit", "bis", "sobald", "obwohl", "bevor", "ob"].contains(
        words.first?.lowercased() ?? "") ? 1 : 0
    let mine = who == .her ? "sie" : "er"
    let isTheirs =
      words.indices.contains(start) && words[start].lowercased() == mine && who != .several
    for index in words.indices {
      let word = words[index].lowercased()
      let next = words.indices.contains(index + 1) ? words[index + 1] : ""
      let isBeforeNoun =
        isNoun(next)
        || (words.indices.contains(index + 2) && isNoun(words[index + 2]) && next.hasSuffix("e")
          && !determiners.contains(next.lowercased()))
      let new: String?
      switch word {
      case "sie" where who == .her: new = index == start ? "du" : "dich"
      case "er" where who == .him: new = index == start ? "du" : nil
      case "ihn" where who == .him: new = "dich"
      case "ihm" where who == .him: new = "dir"
      case "ihr" where who == .her:
        // "ihr Hund" is hers. "Ihr Blumen schicken" is to her, and with "ihr Buch bringen" nobody can know.
        if !isBeforeNoun || takesNoArticle.contains(next) {
          new = "dir"
        } else {
          let isForMe = words.contains { $0.lowercased() == "mir" }
          new = index > start && !isForMe && words.contains(where: givesSomething) ? nil : "dein"
        }
      case "sein" where who == .him && isBeforeNoun: new = "dein"
      case "ihre", "ihren", "ihrem", "ihrer", "ihres":
        new = who == .her ? "dein" + word.dropFirst(3) : nil
      case "seine", "seinen", "seinem", "seiner", "seines":
        new = who == .him ? "dein" + word.dropFirst(4) : nil
      case "sich" where isTheirs: new = isDative(words.last ?? "", in: words) ? "dir" : "dich"
      // Somebody else, or several: whom it's about isn't certain.
      case "sie", "er", "ihn", "ihm", "ihr", "ihnen": new = nil
      default: new = words[index]
      }
      guard let new else { return nil }
      words[index] = new
    }
    if isTheirs, let verbAt, words.indices.contains(verbAt) {
      guard let verb = toYou(words[verbAt]) else { return nil }
      words[verbAt] = verb
    }
    return words
  }

  /// "kommt" is "kommst", "hat" is "hast".
  static func toYou(_ verb: String) -> String? {
    let (end, core) = parted(verb)
    if let end { return toYou(core).map { end + $0 } }
    if let known = irregular[verb] { return known }
    guard verb.hasSuffix("t"), verb.count > 2 else { return nil }
    let stem = verb.dropLast()
    if stem.hasSuffix("e") { return stem + "st" }
    return ["s", "ß", "x", "z"].contains(where: stem.hasSuffix) ? verb : stem + "st"
  }

  private static let irregular = [
    "hat": "hast", "ist": "bist", "war": "warst", "hatte": "hattest", "wird": "wirst",
    "wurde": "wurdest", "kann": "kannst", "muss": "musst", "soll": "sollst", "will": "willst",
    "darf": "darfst", "mag": "magst", "möchte": "möchtest", "weiß": "weißt", "würde": "würdest",
    "könnte": "könntest", "sollte": "solltest", "müsste": "müsstest", "wäre": "wärst",
    "hätte": "hättest", "wollte": "wolltest", "konnte": "konntest", "musste": "musstest",
    "durfte": "durftest", "hält": "hältst", "tritt": "trittst", "rät": "rätst", "gilt": "giltst",
    "braucht": "brauchst", "kam": "kamst", "ging": "gingst",
  ]

  /// "beeilen" is "beeil", "geben" is "gib", "warten" is "warte".
  static func imperative(_ verb: String) -> String? {
    let known = [
      "sein": "sei", "haben": "hab", "werden": "werd", "tun": "tu", "geben": "gib",
      "nehmen": "nimm",
      "lesen": "lies", "sehen": "sieh", "sprechen": "sprich", "helfen": "hilf",
      "vergessen": "vergiss", "essen": "iss", "werfen": "wirf", "treffen": "triff",
      "treten": "tritt",
      "brechen": "brich", "versprechen": "versprich", "gehen": "geh", "wissen": "wisse",
      "empfehlen": "empfiehl", "halten": "halt", "messen": "miss", "unternehmen": "unternimm",
      "übernehmen": "übernimm",
    ]
    if let form = known[verb] { return form }
    if verb.hasSuffix("eln") { return verb.dropLast(3) + "le" }
    if verb.hasSuffix("ern") { return verb.dropLast(1) + "e" }
    guard verb.hasSuffix("en"), verb.count > 4 else { return nil }
    let stem = String(verb.dropLast(2))
    let needsE = stem.contains(#/(?:[dt]|[^aeiouäöülrmnh][mn]|ig)$/#)
    return needsE ? stem + "e" : stem
  }

  // MARK: Words

  private static let ends = [
    "zusammen", "herunter", "hinunter", "vorbei", "zurück", "runter", "heraus", "hinaus", "herein",
    "hinein", "voraus", "wieder", "weiter", "bereit", "kaputt", "statt", "rüber", "krank", "runter",
    "fest", "frei", "leid", "teil", "heim", "hoch", "rauf", "raus", "rein", "nach", "auf", "aus",
    "bei",
    "ein", "her", "hin", "los", "mit", "ran", "vor", "weg", "weh", "ab", "an", "da", "um", "zu",
  ]
  private static var whole: Regex<Substring> {
    #/^(?:antwort|umarm|umgeb|umgeh|abonnier|einig|herrsch|hinder|hink|zupf|zuck|beicht|beiß|wiederhol|angel|angl|anker|dank|darf|dauer|weine|weint|frei(?:e|en|t)$|teil(?:e|t|st|en)$|ausse|hert|nachtr?$|einen$|losen$|raste|rauch|reini|heimat|festig|hocht)/#
  }

  /// "anrufe" is "rufe" and "an", "antworte" is one word.
  static func parted(_ verb: String) -> (String?, String) {
    let low = verb.lowercased()
    guard !low.contains(whole),
      let end = ends.first(where: { low.hasPrefix($0) && low.count - $0.count >= 3 })
    else { return (nil, verb) }
    let core = String(verb.dropFirst(end.count))
    guard core.contains(#/[aeiouäöüy]/#),
      !core.hasPrefix("ge") || core.contains(#/^ge(?:h|b|n|w|f)/#)
    else {
      return (nil, verb)
    }
    return (end, core)
  }

  /// Whether that's the verb of the sentence, in the form that goes with who does it.
  private static func isFinite(_ word: String, of subject: String) -> Bool {
    let low = parted(word).1.lowercased()
    guard !isNoun(word), !notVerbs.contains(word.lowercased()) else { return false }
    if helpers.contains(low) { return true }
    switch subject.lowercased() {
    case "ich":
      return low.hasSuffix("e")
        || low.contains(
          #/^(?:hab|komm|geh|fahr|mach|bring|hol|ruf|freu|meld|schreib|sag|bleib|brauch|tu)$/#)
    case "wir": return low.hasSuffix("en") || low.hasSuffix("ern") || low.hasSuffix("eln")
    default: return low.hasSuffix("t") || low.hasSuffix("en") || low.hasSuffix("te")
    }
  }

  private static let helpers: Set = [
    "bin", "bist", "ist", "sind", "war", "waren", "habe", "hab", "hat", "haben", "hatte", "hatten",
    "werde", "wird", "werden", "wurde", "wurden", "würde", "würden", "kann", "können", "konnte",
    "konnten", "könnte", "könnten", "muss", "müssen", "musste", "mussten", "müsste", "soll",
    "sollen",
    "sollte", "sollten", "will", "wollen", "wollte", "wollten", "darf", "dürfen", "durfte", "mag",
    "mögen", "möchte", "möchten", "weiß", "wissen", "wusste", "wäre", "wären", "hätte", "hätten",
    "kam", "kamen", "ging", "gingen", "fuhr", "fuhren", "lief", "blieb", "stand", "lag", "gab",
    "fand",
    "sah", "rief", "tue", "tut", "gibt",
  ]
  private static let notVerbs: Set = [
    "müde", "heute", "gerne", "alleine", "gerade", "böse", "leise", "bitte", "nicht", "jetzt",
    "zuletzt", "leicht", "schlecht", "gut", "recht", "bereit", "nett", "spät", "satt", "kaputt",
    "bekannt", "morgen", "oben", "unten", "draußen", "zusammen", "zufrieden", "offen",
  ]
  private static let pronouns: Set = [
    "ich", "wir", "du", "er", "sie", "es", "ihr", "man", "das", "alles", "jemand", "niemand",
    "nichts", "mir", "mich", "uns", "keiner", "wer", "was",
  ]
  private static let determiners: Set = [
    "der", "die", "das", "den", "dem", "ein", "eine", "einen", "mein", "meine", "meinen", "dein",
    "deine", "sein", "seine", "ihr", "ihre", "unser", "unsere", "kein", "keine", "dieser", "diese",
    "dieses", "alle", "beide", "viele", "zwei", "drei",
  ]
  private static let prepositions: Set = [
    "am", "an", "im", "in", "auf", "um", "bei", "beim", "zum", "zur", "mit", "nach", "vor", "ab",
    "seit",
    "für", "wegen", "ohne", "von", "vom",
  ]

  /// Speech recognition writes German nouns and names with a capital.
  private static func isNoun(_ word: String) -> Bool { word.first?.isUppercase == true }
  private static func isThem(_ word: String?) -> Bool {
    ["sie", "er"].contains(word?.lowercased() ?? "")
  }
  private static func isAboutSomebody(_ word: String) -> Bool {
    ["sie", "er", "ihn", "ihm", "ihr"].contains(word.lowercased())
  }

  private static let takesNoArticle: Set = [
    "Bescheid", "Blumen", "Geld", "Kaffee", "Tee", "Essen", "Fotos", "Bilder", "Geschenke", "Glück",
    "Zeit", "Brot", "Milch", "Suppe", "Pizza", "Wasser", "Recht", "Unterlagen", "Details",
  ]

  /// "ihr Blumen schicke" is to her, "ihr Auto repariere" is hers.
  private static func givesSomething(_ verb: String) -> Bool {
    !isNoun(verb)
      && parted(verb).1.lowercased().contains(
        #/^(?:ge)?(?:geb|gib|schick|bring|brach|leih|lieh|schuld|kauf|zeig|schenk|schreib|schrieb|sag|wünsch|koch|hol|besorg|zahl)/#
      )
  }

  /// "sich etwas wünschen" is for oneself: "dir", and not "dich".
  private static func isDative(_ verb: String, in words: [String]) -> Bool {
    let low = verb.lowercased()
    let every = words.filter { !isNoun($0) }.map { $0.lowercased() }
    if every.contains(where: {
      $0.contains(
        #/^(?:wünsch|anseh|ansieh|anschau|merk|überleg|leist|ausdenk|ausdach|aussuch|anhör|vorstell)/#
      )
    }) {
      return true
    }
    let all = Set(words.map { $0.lowercased() })
    return !all.isDisjoint(with: ["sorgen", "zeit", "mühe", "hände", "zähne", "gedanken"])
      || low.contains(#/^(?:kauf|besorg|bestell|leih|hol)/#)
  }

  private static func capitalized(_ words: String) -> String {
    words.prefix(1).uppercased() + words.dropFirst()
  }
}
