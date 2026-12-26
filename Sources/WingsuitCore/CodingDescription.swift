import Foundation

/// Nobody orders software in one tidy sentence. They say who should do it ("paste this into Claude"), or they just tell what they have in mind.
extension CodingWish {
  /// "Start a new Claude Code session: …", "tell Codex to …": who's meant, and what's left when that's taken away. Nil when both are named, or nobody.
  public static func handsOver(_ text: String) -> (worker: CodingWorker, rest: String)? {
    guard let worker = worker(in: text) else { return nil }
    // "Cloud code" is how the recognizer writes it, more often than not.
    let name = "(?:claude|cloud|codex)(?:[ -]code)?"
    let filler =
      "(?:(?:hey|ok|okay|so|and|then|now|please|kaido|can you|could you|just|bitte|und|dann|jetzt|kannst du)[ ,.!:]+)*"
    let ways = [
      "(?:start|open|run|create|begin|launch|make|spin up|starte|öffne|mach)(?: up)?(?: me)?(?: an?| the| eine?)?(?: new| neue)? \(name)(?: session| chat| project| sitzung| projekt)?",
      "(?:paste|put|give|send|hand|pass|copy|throw|run|do|start|build|make|gib|schick|pack)(?: all of)?(?: this| that| it| everything| the following| what i(?: just)? said| das| es| alles)?(?: over)?(?: in| into| to| in to| an)(?: an?| the| my)?(?: new)? \(name)(?: session| chat)?",
      "(?:tell|let|ask|have|get|sag|lass)(?: me)? \(name)(?: to| that|,)?",
      "\(name)(?: should| soll|,|:)",
    ]
    let joint =
      "(?:[ ,.:;–-]+(?:and|that|to|for|with|where|which|say|says|tell it to|run it|und|der|die|das|mit)\\b)*[ ,.:;–-]*"
    for way in ways {
      guard let pattern = try? Regex("^\(filler)\(way)(?![a-zäöü])\(joint)").ignoresCase(),
        let match = text.prefixMatch(of: pattern)
      else { continue }
      let rest = text[match.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
      // "… and start a new session" is still only about where.
      let isOnlyWhere = rest.wholeMatch(
        of:
          /(?:start|open|run|create|begin|make)(?: it)?(?: in)?(?: an?| the)?(?: new)?(?: session| chat| project| one)?(?: for (?:it|that|this|me))?(?: please| now)*[.!]?/
          .ignoresCase())
      return (worker, isOnlyWhere == nil ? rest : "")
    }
    return nil
  }

  /// The one that's named, as long as it's only one of them.
  public static func worker(in text: String) -> CodingWorker? {
    let words = text.lowercased()
    let isClaude = words.contains(/\bclaude\b|\bcloud[ -]code\b|\bcloud session\b/)
    let isCodex = words.contains(/\bcodex\b/)
    guard isClaude != isCodex else { return nil }
    return isClaude ? .claude : .codex
  }

  /// "I have an idea for an app. People can write down what they eat, and there should be a chart": nobody says that about something that's there.
  static func isDescription(_ words: [String]) -> Bool {
    guard words.count >= 14 else { return false }
    let things: Set = [
      "app", "website", "webseite", "homepage", "game", "spiel", "webapp", "tool", "dashboard",
      "extension", "shop", "platform", "plattform", "tracker", "bot", "site",
    ]
    let articles: Set = ["a", "an", "new", "own", "ein", "eine", "einen", "einer", "neue"]
    // What it is, said early on, with not more than a few words before it: "a little dark habit tracker".
    let start = words.prefix(32)
    guard
      let thing = start.indices.first(where: { index in
        things.contains(words[index])
          && words[max(0, index - 4)..<index].contains(where: articles.contains)
      })
    else { return false }
    // "Send Anna a message that I need an app": it's for somebody else.
    let others: Set = [
      "mail", "email", "e-mail", "message", "nachricht", "write", "schreib", "schreibe", "send",
      "schick", "schicke", "remind", "erinnere", "note", "notiz", "search", "such", "suche",
      "google", "open", "öffne", "reply", "antworte", "call", "tell", "sag", "translate",
      "calendar", "kalender",
    ]
    guard !words[..<min(thing, 9)].contains(where: others.contains) else { return false }
    let wants: Set = [
      "idea", "ideas", "want", "would", "i'd", "need", "imagine", "build", "make", "create",
      "develop", "concept", "project", "plan", "idee", "möchte", "will", "brauche", "stell",
      "projekt", "bauen", "it's", "called", "hätte",
    ]
    let parts: Set = [
      "should", "must", "needs", "users", "user", "people", "customers", "feature", "features",
      "page", "pages", "screen", "screens", "button", "buttons", "login", "design", "dark",
      "color", "colors", "colour", "database", "list", "menu", "section", "sections", "form",
      "mobile", "responsive", "style", "chart", "animation", "animations", "track", "upload",
      "sollte", "soll", "sollen", "muss", "nutzer", "kunden", "leute", "seite", "seiten", "knopf",
      "farbe", "farben", "liste", "menü", "dunkel", "anmelden",
    ]
    return words.prefix(thing + 3).contains(where: wants.contains)
      && Set(words).intersection(parts).count >= 2
  }
}
