import Foundation

/// "Build me a website for my bakery": said like that there's nothing to think about, and it goes straight to the ones who can do it. "How far are they?" is
/// answered at once, too. Whatever could mean something else is left to the model.
public enum CodingWish: Sendable, Hashable {
  /// Everything that was said, because every detail counts.
  case build(String)
  /// The same for a project that's there: "fix the login in my flower shop". `folder` is its name.
  case repair(String, folder: String)
  /// "The headline on the new website should be green", about what's being built or was finished lately.
  case change(String)
  case status, stop, goOn, open

  /// `isBusy`: there's a project somebody could ask about. `isFresh`: one is finished, and they've just been told that they can open it.
  public init?(
    _ text: String, isBusy: Bool, isFresh: Bool = false, folders: () -> [String] = { [] },
    isApp: (String) -> Bool = { _ in false }
  ) {
    let words = Self.words(text)
    guard words.count >= 2, words.count <= 1500 else { return nil }
    if Self.asksToOpen(words, isBusy: isBusy, isFresh: isFresh) {
      self = .open
      return
    }
    if isBusy, let ask = Self.ask(words) {
      self = ask
      return
    }
    if isBusy, Self.asksForChange(words) {
      self = .change(text.trimmingCharacters(in: .whitespacesAndNewlines))
      return
    }
    if let folder = Self.project(in: words, among: folders, isApp: isApp) {
      self = .repair(text.trimmingCharacters(in: .whitespacesAndNewlines), folder: folder)
      return
    }
    if Self.isOrder(words, isApp) {
      self = .build(text.trimmingCharacters(in: .whitespacesAndNewlines))
      return
    }
    // "Tell Claude to make the headline bigger", "paste this into Claude: an app where …".
    if let (_, rest) = Self.handsOver(text), case let left = Self.words(rest), left.count >= 3 {
      let isNew =
        Self.isDescription(left) || Self.thing(in: left.prefix(25)[...], isBuilt: true) != nil
      self = isBusy && !isNew ? .change(rest) : .build(rest)
      return
    }
    guard Self.isDescription(words), !Self.isElsewhere(words, isApp) else { return nil }
    self = .build(text.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  private static func words(_ text: String) -> [String] {
    text.lowercased().replacing("’", with: "'").split {
      !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "-" && $0 != "."
    }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".-")) }.filter { !$0.isEmpty }
  }

  // MARK: Orders

  /// These are only said about software. "Make" and "write" are said about everything.
  private static let builders: Set = [
    "build", "code", "program", "develop", "bau", "baue", "programmier", "programmiere",
    "entwickle",
    "entwickel",
  ]
  private static let makers: Set = [
    "make", "create", "write", "mach", "mache", "erstell", "erstelle", "schreib", "schreibe",
  ]
  private static let certain: Set = [
    "website", "webseite", "homepage", "webapp", "web-app", "api", "backend", "landingpage",
    "app", "iphone-app", "mac-app",
  ]
  private static let likely: Set = [
    "game", "spiel", "script", "skript", "bot", "extension", "erweiterung", "plugin", "dashboard",
    "tool", "program", "programm", "software", "library", "widget", "clone", "calculator",
    "tracker",
    "generator", "shop", "blog", "server", "crawler", "scraper", "page", "site", "seite", "webpage",
    "portfolio", "chatbot", "quiz", "prototype", "prototyp", "database", "datenbank",
  ]
  private static let pairs: Set = [
    "web site", "web app", "landing page", "discord bot", "telegram bot", "browser extension",
    "chrome extension", "python script", "command line", "web page", "internet seite",
  ]
  private static let before: Set = [
    "hey", "kaido", "please", "can", "could", "you", "ok", "okay", "so", "and", "now", "i", "want",
    "need", "to", "would", "like", "let's", "lets", "go", "bitte", "kannst", "du", "ich", "will",
    "möchte", "mal", "dass", "just", "um", "uh", "let", "have", "get", "ask", "tell", "codex",
    "claude", "both", "of", "them", "should", "start", "up", "use", "agents", "programmers", "lass",
    "sag", "und", "die", "programmierer", "beide", "with",
  ]

  /// What can come after "a website".
  private static let joints: Set = [
    "for", "that", "which", "who", "with", "where", "to", "in", "like", "about", "called", "named",
    "using", "so", "and", "on", "of", "from", "as", "showing", "please", "my", "our", "i", "we",
    "you", "people", "it", "today", "now", "für", "mit", "das", "die", "der", "den", "dem", "wo",
    "zum", "zur", "namens", "wie", "um", "über", "auf", "von", "bitte", "ich", "wir", "man", "und",
    "damit", "womit", "worauf", "es", "sie", "er", "aus", "bei", "jetzt", "welche", "welches",
    "built", "programmed", "coded", "developed", "gebaut", "programmiert",
  ]

  /// "Mach die App zu", "make my website bigger", "build a house in this game": that one is there already.
  private static let there: Set = [
    "the", "this", "that", "my", "our", "your", "in", "on", "to", "of", "der", "die", "das", "den",
    "dem", "diese", "dieses", "diesen", "meine", "meinen", "mein", "unsere", "im", "auf", "zu",
  ]

  /// Where it stands what's to be made, first word to last, when the words around it leave no doubt. `isBuilt`: the verb is only said about software.
  private static func thing(
    in words: ArraySlice<String>, isBuilt: Bool, end: Int? = nil
  ) -> ClosedRange<Int>? {
    func pair(_ index: Int) -> Bool {
      index + 1 < words.endIndex && pairs.contains(words[index] + " " + words[index + 1])
    }
    guard
      let first = words.indices.first(where: {
        certain.contains(words[$0]) || isBuilt && likely.contains(words[$0]) || pair($0)
      }), words[..<first].allSatisfy({ !there.contains($0) })
    else { return nil }
    let last = pair(first) ? first + 1 : first
    // "Make an app folder", "write an app store review", "make a website bookmark": it has to be the last word of what's made.
    if last + 1 < words.endIndex, last + 1 != end {
      let next = words[last + 1]
      guard joints.contains(next) || certain.contains(next) || likely.contains(next) else {
        return nil
      }
    }
    return first...last
  }

  /// "Build me a website", "let Codex and Claude make an app". The words before the verb say nothing else.
  private static func isPlainOrder(_ words: [String]) -> Bool {
    guard let at = words.firstIndex(where: { builders.contains($0) || makers.contains($0) }),
      words[..<at].allSatisfy(before.contains)
    else { return false }
    return thing(in: words[(at + 1)...].prefix(9), isBuilt: builders.contains(words[at])) != nil
  }

  private static let beforeGerman: Set = [
    "kannst", "könntest", "kann", "du", "mir", "uns", "mal", "bitte", "lass", "lasst", "codex",
    "claude", "und", "ich", "wir", "will", "wollen", "möchte", "möchten", "würde", "würdest",
    "gern",
    "gerne", "soll", "sollen", "sollt", "ihr", "hey", "kaido", "jetzt", "doch", "eben", "schnell",
    "einfach", "hätte", "hätten", "ok", "okay", "also", "äh", "ähm", "so", "dass", "von",
  ]

  /// "Kannst du mir eine Webseite für mein Café bauen", "Codex soll ein Spiel programmieren": here the verb comes last.
  private static func isGermanOrder(_ words: [String]) -> Bool {
    var end = words.count
    while end > 0, ["bitte", "mal", "lassen", "danke", "ja", "oder"].contains(words[end - 1]) {
      end -= 1
    }
    let built: Set = ["bauen", "programmieren", "entwickeln", "coden"]
    let made: Set = ["erstellen", "machen", "schreiben", "basteln"]
    guard end > 3, built.contains(words[end - 1]) || made.contains(words[end - 1]),
      let article = words[..<end].firstIndex(where: {
        ["ein", "eine", "einen", "ne", "nen"].contains($0)
      }), words[..<article].allSatisfy(beforeGerman.contains),
      let thing = thing(
        in: words[article..<(end - 1)], isBuilt: built.contains(words[end - 1]), end: end - 1)
    else { return false }
    // An adjective or two may stand between them.
    return thing.lowerBound - article <= 4
  }

  /// "I need a website for my shop", "ich hätte gern eine Homepage für unseren Verein", "have an app built". A site for something of their own isn't one
  /// they're looking for.
  private static func needsOne(_ words: [String]) -> Bool {
    let wants: Set = [
      "need", "want", "like", "love", "brauche", "brauchen", "hätte", "hätten", "will",
    ]
    let has: Set = ["have", "get", "want", "need", "like", "love", "will", "möchte"]
    guard let at = words.prefix(7).lastIndex(where: { wants.contains($0) || has.contains($0) }),
      words[..<at].allSatisfy({
        before.contains($0) || beforeGerman.contains($0) || wants.contains($0) || $0 == "i'd"
      }),
      let thing = thing(in: words[(at + 1)...].prefix(10), isBuilt: false)
    else { return false }
    let after = Array(words[(thing.upperBound + 1)...])
    let done: Set = ["built", "programmed", "coded", "developed", "gebaut", "programmiert"]
    if has.contains(words[at]), after.prefix(12).contains(where: done.contains) { return true }
    // An app for one's taxes is probably one that's there.
    let isSite = words[thing] != ["app"]
    return isSite && wants.contains(words[at]) && after.count > 2
      && ["for", "für"].contains(after[0])
      && ["my", "our", "mein", "meine", "meinen", "unser", "unsere", "unseren"].contains(after[1])
  }

  private static func isOrder(_ words: [String], _ isApp: (String) -> Bool) -> Bool {
    (isPlainOrder(words) || isGermanOrder(words) || needsOne(words)) && !isElsewhere(words, isApp)
  }

  /// "In Lovable": one of these builds it itself, on the screen, and that's what they want.
  private static func isElsewhere(_ words: [String], _ isApp: (String) -> Bool) -> Bool {
    let places: Set = [
      "lovable", "wix", "squarespace", "wordpress", "webflow", "framer", "figma", "canva", "roblox",
      "studio", "bubble", "bolt", "v0", "replit", "cursor", "xcode", "shopify", "notion",
      "airtable",
    ]
    for (index, word) in words.enumerated() where index > 0 && index + 1 < words.count {
      guard ["in", "with", "on", "using", "mit", "bei", "auf"].contains(word) else { continue }
      let name = words[index + 1]
      if ["claude", "codex", "cloud"].contains(name) { continue }
      if places.contains(name) || isApp(name) { return true }
    }
    return false
  }

  /// It has to be called the new one, or the project: any page on the screen can have a headline.
  private static func asksForChange(_ words: [String]) -> Bool {
    let sites: Set = [
      "website", "webseite", "page", "seite", "app", "site", "homepage", "game", "spiel", "tool",
    ]
    let isMeant = words.indices.contains { index in
      ["new", "neue", "neuen", "neuer"].contains(words[index]) && index + 1 < words.count
        && sites.contains(words[index + 1])
    }
    guard isMeant, words.count >= 5,
      !words.contains(where: ["a", "an", "eine", "ein"].contains) || words[0] == "the"
    else { return false }
    let wants: Set = [
      "should", "must", "needs", "need", "has", "have", "soll", "sollte", "sollten", "sollen",
      "muss", "müssen", "braucht",
    ]
    let deeds: Set = [
      "make", "change", "remove", "use", "mach", "ändere", "änder", "entferne", "entfern", "nimm",
    ]
    let asks: Set = [
      "what", "how", "why", "when", "who", "should", "is", "are", "do", "does", "did", "can",
      "could", "would", "has", "have", "was", "wie", "warum", "wann", "wer", "soll", "sollte",
      "ist",
      "sind", "kann", "hat", "haben",
    ]
    return !asks.contains(words[0])
      && (words.contains(where: wants.contains) || deeds.contains(words[0]))
  }

  // MARK: What's there already

  /// Folders that look like somebody's code.
  public static func folders(in place: URL) -> [String] {
    let signs: Set = [
      ".git", "package.json", "Package.swift", "Cargo.toml", "pyproject.toml", "go.mod",
      "index.html", "Gemfile", "pom.xml", "build.gradle", "composer.json", "requirements.txt",
    ]
    let all = (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []
    return all.filter { name in
      guard !name.hasPrefix(".") else { return false }
      let inside = try? FileManager.default.contentsOfDirectory(
        atPath: place.appending(path: name).path)
      return inside.map { !signs.isDisjoint(with: $0) } ?? false
    }.sorted()
  }

  private static func parts(_ name: String) -> [String] {
    name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }

  /// "Flower shop", "the flower-shop project" → "flower-shop". The one with the most words in it.
  public static func folder(called name: String, among folders: [String]) -> String? {
    let said = Set(parts(name))
    let joined = parts(name).joined()
    return folders.filter { folder in
      let words = parts(folder)
      return !words.isEmpty && (said.isSuperset(of: words) || joined.contains(words.joined()))
    }.max { parts($0).count < parts($1).count }
  }

  /// Only when it's certainly about the code: something that's done to code, and a project by its name. A project is often called what other things are called,
  /// too, so "add the portfolio page to my reading list" and "update the Slack app" are for somebody who thinks about it.
  private static func project(
    in words: [String], among folders: () -> [String], isApp: (String) -> Bool
  ) -> String? {
    guard words.count >= 4 else { return nil }
    let deeds: Set = [
      "fix", "repair", "debug", "refactor", "implement", "reparier", "repariere", "behebe", "beheb",
      "add", "change", "improve", "make", "build", "ändere", "änder", "füg", "füge", "verbessere",
      "verbesser", "bau", "baue", "broken", "kaputt", "crashes", "bug", "fehler",
    ]
    // What only software has. The others have to stand right beside the name.
    let certain: Set = [
      "login", "bug", "bugs", "fehler", "code", "repo", "repository", "api", "feature", "tests",
      "backend", "frontend", "button", "crashes",
    ]
    let nouns: Set = [
      "project", "projekt", "app", "website", "webseite", "site", "page", "seite", "homepage",
      "game", "spiel", "repo", "repository", "code",
    ]
    guard words.prefix(12).contains(where: deeds.contains),
      words.contains(where: { certain.contains($0) || nouns.contains($0) }),
      // Only now: looking into the user's folder for every sentence would make macOS ask about it out of the blue.
      let folder = folder(called: words.joined(separator: " "), among: folders())
    else { return nil }
    // "Flower-shop", "flower shop" and "FlowerShop" are one name.
    let name = parts(folder).joined()
    let place = words.indices.lazy.compactMap { start -> ClosedRange<Int>? in
      var said = ""
      for end in start..<min(start + 5, words.count) {
        said += parts(words[end]).joined()
        if said == name { return start...end }
      }
      return nil
    }.first
    guard let place else { return nil }
    let isCertain = words.contains(where: certain.contains)
    let beside = [place.lowerBound - 1, place.upperBound + 1].contains { index in
      words.indices.contains(index) && nouns.contains(words[index])
    }
    guard isCertain || beside, isCertain || !isApp(folder) else { return nil }
    // "Add … to X": then X is what it's added to.
    if let verb = words.firstIndex(where: { ["add", "füg", "füge"].contains($0) }) {
      let to = words[verb...].lastIndex {
        ["to", "in", "into", "for", "zu", "zum", "zur", "im", "ins", "für", "on", "auf"].contains(
          $0)
      }
      guard let to, to < place.lowerBound else { return nil }
    }
    return folder
  }

  // MARK: Looking at it

  /// "Open it", right after it was finished. Later it has to be said what's meant.
  private static func asksToOpen(_ words: [String], isBusy: Bool, isFresh: Bool) -> Bool {
    let core = words.filter {
      ![
        "please", "bitte", "mal", "kaido", "hey", "ok", "okay", "now", "jetzt", "just", "yes", "ja",
      ]
      .contains($0)
    }.joined(separator: " ")
    if isFresh,
      [
        "open it", "open that", "show it", "show me", "show it to me", "show me it", "let me see",
        "let me see it", "öffne es", "öffne das", "zeig es", "zeig es mir", "zeig her", "zeig",
        "zeig es her", "mach es auf", "lass sehen", "lass mal sehen",
      ].contains(core)
    {
      return true
    }
    guard isBusy else { return false }
    return core.wholeMatch(
      of:
        /(open|show( me)?|öffne|zeig( mir)?) (the|my|das|die|mein|meine) ((finished|fertige|new|neue) )?(project|coding project|projekt|programmierprojekt)/
    ) != nil
  }

  // MARK: Questions

  private static let topics: Set = [
    "codex", "claude", "project", "projekt", "coding", "website", "webseite", "app", "game",
    "spiel",
    "they", "die", "code", "homepage", "page", "seite", "bot", "programm",
  ]

  private static func ask(_ words: [String]) -> CodingWish? {
    guard words.count <= 12 else { return nil }
    let text = words.joined(separator: " ")
    let isAbout = !topics.isDisjoint(with: words)
    let asks = [
      "how far", "how's", "how is", "how are", "status", "what are", "what's", "is it done",
      "are they done", "finished", "ready yet", "coming along", "progress", "wie weit", "was macht",
      "was machen", "schon fertig", "wie läuft", "wie steht", "fortschritt", "are codex",
      "are claude", "are the programmers", "any news", "kommen", "where are", "was neues", "neues",
      "wie geht",
    ]
    if isAbout, asks.contains(where: text.contains) {
      // "How is the weather app called" isn't about how far it is.
      let goes = [
        "how far", "status", "progress", "done", "finished", "ready", "going", "coming", "doing",
        "wie weit", "macht", "machen", "fertig", "läuft", "steht", "fortschritt", "getting",
        "still", "busy", "news", "voran", "neues", "where are", "wie geht",
      ]
      return goes.contains(where: text.contains) ? .status : nil
    }
    let coding = ["codex", "claude", "coding", "project", "projekt"].contains(where: words.contains)
    guard coding, words.count <= 6 else { return nil }
    if ["stop", "cancel", "stopp", "halt", "beende"].contains(where: words.contains) {
      return .stop
    }
    if ["continue", "resume", "weiter", "weitermachen"].contains(where: words.contains) {
      return .goOn
    }
    return nil
  }
}

/// "Build me a website for my bakery … with opening hours … and a contact form." Whoever describes something out loud pauses to think, and a
/// pause ends the sentence for the recognizer. What comes next still belongs to the order.
public enum OrderTail {
  private static func words(_ text: String) -> [String] {
    text.lowercased().replacing("’", with: "'").split {
      !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "-"
    }.map(String.init)
  }

  private static let fillers: Set = [
    "um", "uh", "uhm", "oh", "ah", "hmm", "yeah", "yes", "so", "well", "like", "okay", "ok", "äh",
    "ähm", "ach", "ja", "naja", "halt", "also", "please", "bitte",
  ]
  /// Nobody ends a sentence with these.
  private static let dangling: Set = [
    "with", "and", "for", "a", "an", "the", "that", "which", "of", "to", "in", "on", "where", "my",
    "our", "or", "like", "using", "um", "uh", "mit", "und", "für", "ein", "eine", "einen", "der",
    "die", "das", "den", "dem", "wo", "zu", "im", "auf", "mein", "meine", "meinen", "meiner",
    "oder",
    "wie", "äh", "ähm", "damit", "dass",
  ]
  private static let starts: [String] = [
    "and", "with", "but", "plus", "for", "in", "that", "which", "where", "it should", "it needs",
    "it has to", "it must", "they should", "there should", "make it", "make sure", "use",
    "the page",
    "the site", "the website", "the app", "the design", "the colors", "the colours", "maybe",
    "ideally", "including", "as well as", "something like", "i want it", "i'd like it", "und",
    "mit",
    "aber", "außerdem", "auch", "für", "im", "wo", "dass", "damit", "es soll", "sie soll",
    "er soll",
    "es muss", "sie muss", "es braucht", "sie braucht", "da soll", "dort soll", "die seite",
    "die app", "das design", "die farben", "am besten", "vielleicht", "so was wie", "sowas wie",
    "mach es", "mach sie", "nimm",
  ]

  public static func isCutOff(_ text: String) -> Bool {
    words(text).last.map(dangling.contains) ?? false
  }

  /// What's left after "and", for whoever wants to know whether it's an order of its own.
  public static func withoutStart(_ text: String) -> String {
    var words = words(text)
    while let first = words.first,
      fillers.contains(first) || ["and", "und", "but", "aber"].contains(first)
    {
      words.removeFirst()
    }
    return words.joined(separator: " ")
  }

  /// `after`: what they've said before.
  public static func goesOn(_ text: String, after before: String) -> Bool {
    let said = Array(words(text).drop(while: fillers.contains))
    guard let first = said.first else { return false }
    // "Where people can book a table" belongs to it, "where is my file?" doesn't, and neither does "in ten minutes, remind me …".
    let open: Set = ["that", "which", "where", "in", "wo", "im", "for", "für", "dass"]
    if open.contains(first), said.count > 1 {
      let asks: Set = [
        "is", "are", "was", "were", "do", "does", "did", "can", "could", "should", "will", "has",
        "have", "ist", "sind", "war", "hat", "kann", "soll", "am", "a", "an", "one", "two", "ten",
        "zehn", "einer", "zwei",
      ]
      if text.contains("?") || asks.contains(said[1]) || Double(said[1]) != nil { return false }
    }
    if isCutOff(before) { return true }
    let line = said.joined(separator: " ")
    return starts.contains { line == $0 || line.hasPrefix($0 + " ") }
  }
}
