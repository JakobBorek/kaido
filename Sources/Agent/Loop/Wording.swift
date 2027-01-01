import Foundation
import WingsuitCore

/// Reads what the user means from how they say it. Everything here is cheap and local, and leans to
/// the harmless side when in doubt.
enum Wording {
  // MARK: Showing instead of doing

  /// Whether the user wants to be shown how, rather than have it done (§2.20).
  static func asksToBeShown(_ text: String) -> Bool {
    let words = normalized(text)
    if asksToAct(text) { return false }
    let start = droppingCourtesy(words)
    if teachingOpenings.contains(where: { start.hasPrefix($0 + " ") }) {
      // "Where is the airport?" and "how do I get there by car?" are about the world, not about the app. The model decides then.
      let isAboutTheWorld = worldly.contains { (start + " ").hasPrefix($0 + " ") }
      if !isAboutTheWorld || controls.contains(where: { contains(words, $0) }) { return true }
    }
    return teachingPhrases.contains { contains(words, $0) }
  }

  /// "Just do it for me": ends teaching that was only guessed from the wording.
  static func asksToAct(_ text: String) -> Bool {
    let words = normalized(text)
    return actingPhrases.contains { contains(words, $0) }
  }

  // MARK: Steering a running task

  /// The user takes back what was planned, so the rest of a batch mustn't run.
  static func isCorrection(_ text: String) -> Bool {
    let words = normalized(text)
    if correctionOpenings.contains(where: { words == $0 || words.hasPrefix($0 + " ") }) {
      return true
    }
    return correctionPhrases.contains { contains(words, $0) }
  }

  /// More for later, which leaves what's being done alone: "and then close it". Anything else the user says
  /// while a task runs is about what it's doing now, so it changes course at once.
  static func isForLater(_ text: String) -> Bool {
    let words = normalized(text)
    return laterOpenings.contains { words.hasPrefix($0 + " ") }
  }

  /// Enough of a sentence to hold still for: two words, or the app's name.
  static func isTalk(_ text: String) -> Bool {
    let words = normalized(text).split(separator: " ").map(String.init)
    return words.count >= 2 || words.first.map(ownNames.contains) == true
  }

  /// "Kaido, open Safari", "forget that and …", "do this instead": the user pushes the old task aside. Returns the new one,
  /// without the name. Nil when the words only add to it or are for later.
  static func replacement(_ text: String) -> String? {
    var words = text.split(whereSeparator: \.isWhitespace)
    var isCalled = false
    while let first = words.first.map({ normalized(String($0)) }) {
      if ownNames.contains(first) { isCalled = true } else if !callings.contains(first) { break }
      words.removeFirst()
    }
    let rest = words.joined(separator: " ")
    let plain = normalized(rest)
    // Three words can stand alone. "Kaido, the blue one" needs what came before.
    guard plain.split(separator: " ").count >= 3, !isForLater(rest), !asksForParallelTask(rest),
      !["the ", "that ", "this ", "it ", "den ", "die ", "das "].contains(where: plain.hasPrefix)
    else { return nil }
    guard isCalled || pushes.contains(where: { contains(normalized(text), $0) }) else { return nil }
    return rest
  }

  /// "No wait, open Chrome" without its beginning.
  static func withoutCallings(_ text: String) -> String {
    var words = text.split(whereSeparator: \.isWhitespace)
    while words.count > 1, let first = words.first.map({ normalized(String($0)) }),
      callings.contains(first) || ["and", "then", "und", "dann", "also"].contains(first)
    {
      words.removeFirst()
    }
    return words.joined(separator: " ")
  }

  private static let callings: Set<String> = [
    "hey", "hei", "hay", "hi", "ok", "okay", "no", "nope", "stop", "wait", "um", "uh", "so",
    "please", "now", "nein",
    "halt", "warte", "stopp",
  ]
  private static let pushes = [
    "instead", "forget that", "forget it", "forget about that", "never mind", "nevermind",
    "stop that and",
    "stop it and", "stop doing that", "drop that", "leave that", "cancel that and",
    "something else", "stattdessen",
    "vergiss das", "vergiss es", "lass das",
  ]

  // MARK: Buttons

  /// "Click send", "press the Save button", "send it": the names the button may have. Nil when the words ask
  /// for anything more than one press, which is for the model.
  static func button(in text: String) -> [String]? {
    // People say it again when nothing seems to happen: "click send, click send, send the message".
    let all = text.split { ",.!;\n".contains($0) }
      .map { droppingCourtesy(normalized(String($0))) }
    let parts = all.filter { !$0.isEmpty && !courtesies.contains($0) }
    let found = parts.map(oneButton)
    guard let first = found.first, let names = first, parts.count <= 6,
      found.allSatisfy({ $0 == names })
    else { return nil }
    return names
  }

  private static func oneButton(_ words: String) -> [String]? {
    if sendPhrases.contains(words) { return sendNames }
    let verbs = [
      "click on", "click", "press", "tap on", "tap", "hit", "push", "klick auf", "klicke auf",
      "klick", "klicke", "drück auf", "drücke auf", "drück", "drücke", "tippe auf", "tipp auf",
    ]
    guard let verb = verbs.first(where: { words.hasPrefix($0 + " ") }) else { return nil }
    var name = Substring(words.dropFirst(verb.count + 1))
    for article in ["the ", "den ", "die ", "das ", "a "] where name.hasPrefix(article) {
      name = name.dropFirst(article.count)
    }
    for kind in [" button", " knopf", " taste", " link", " tab"] where name.hasSuffix(kind) {
      name = name.dropLast(kind.count)
    }
    let parts = name.split(separator: " ")
    guard (1...4).contains(parts.count), !parts.contains(where: { vagueNames.contains(String($0)) })
    else { return nil }
    return ["send", "senden", "absenden"].contains(String(name)) ? sendNames : [String(name)]
  }

  /// How people say a label: "Send (⌘Enter)" is "send", and "Inbox 12" is "inbox".
  static func spokenLabel(_ label: String) -> String {
    var words = normalized(label.replacing(/[(\[].*?[)\]]/, with: " ")).split(separator: " ")
    while words.count > 1, words.last?.allSatisfy(\.isNumber) == true { words.removeLast() }
    return words.joined(separator: " ")
  }

  private static let sendPhrases: Set<String> = [
    "send", "send it", "send that", "send this", "send it now", "send now", "send the message",
    "send this message", "send the mail", "send the email", "just send it", "senden", "absenden",
    "abschicken", "sende es", "sende es ab", "schick es ab", "schick es", "schick ab",
    "schick das ab",
    "schick die nachricht ab", "sende die nachricht", "nachricht senden",
  ]
  private static let sendNames = [
    "send", "send message", "send now", "send email", "send mail", "senden", "absenden",
    "nachricht senden", "jetzt senden",
  ]
  /// Only the screen or what was said before tells which one is meant.
  private static let vagueNames: Set<String> = [
    "it", "that", "this", "there", "here", "one", "first", "second", "third", "last", "next to",
    "and",
    "then", "to", "with", "until", "again", "twice", "all", "every", "es", "da", "dort", "hier",
    "und",
    "erste", "ersten", "zweite", "zweiten", "letzte", "letzten", "alle", "or", "of", "in", "on",
  ]

  // MARK: Questions

  /// "Don't ask me anything": the task decides for itself. Nil when the words say nothing about it.
  static func wantsQuestions(_ text: String) -> Bool? {
    let words = normalized(text)
    if silentPhrases.contains(where: { contains(words, $0) }) { return false }
    // "Don't ask Anna" is about Anna.
    for start in ["don't ask", "dont ask", "do not ask", "never ask", "stop asking"] {
      guard let range = (" " + words + " ").range(of: " " + start + " ") else { continue }
      let next = (" " + words + " ")[range.upperBound...].split(separator: " ").first ?? ""
      if [
        "", "me", "any", "anything", "questions", "again", "back", "for", "if", "whether", "just",
        "and", "about",
      ]
      .contains(next) {
        return false
      }
    }
    return askingPhrases.contains { contains(words, $0) } ? true : nil
  }

  /// "I'll open the settings first": more is to come, so it isn't the answer yet.
  static func announces(_ text: String) -> Bool {
    let words = normalized(text)
    return [
      "i'll", "i will", "let me", "now", "next", "first", "one moment", "working on", "opening",
      "ich werde", "ich öffne", "ich schaue", "lass mich", "moment", "zuerst", "jetzt",
    ].contains { words.hasPrefix($0 + " ") }
  }

  /// The request as it was said, without "Hey Kaido, can you please".
  static func withoutCourtesy(_ text: String) -> [String] {
    var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    let idle: Set = [
      "hey", "hi", "ok", "okay", "so", "um", "uh", "please", "can", "could", "would", "will", "you",
      "now", "and", "just", "then", "bitte", "kannst", "könntest", "du", "mal", "also",
    ]
    while words.count > 1, let first = words.first {
      let plain = normalized(first)
      guard idle.contains(plain) || QuitWish.isTheApp(plain) else { break }
      words.removeFirst()
    }
    return words
  }

  /// Nothing but an order to stop. "Stop the music" is a request, not this.
  static func isStop(_ text: String) -> Bool {
    if let stop = StopWish.find(in: text) { return OrderWords.start(in: stop.rest) == nil }
    return stopPhrases.contains(droppingCourtesy(normalized(text))) || callsStop(text)
  }

  /// "Kaido, stop." with somebody else's words around it. The name and the order right beside each other, and nothing behind them that they could
  /// be about: "Kaido, stop the music" is something else.
  static func callsStop(_ text: String) -> Bool {
    let clauses = text.split { ",.!?;:–—".contains($0) }.map { normalized(String($0)) }
      .filter { !$0.isEmpty }
    func isName(_ words: String) -> Bool {
      words.split(separator: " ").last.map { QuitWish.isTheApp(String($0)) } ?? false
        && words.split(separator: " ").count <= 2
    }
    for (index, clause) in clauses.enumerated() {
      if index > 0, isName(clauses[index - 1]), stopPhrases.contains(clause) { return true }
      let words = clause.split(separator: " ").map(String.init)
      guard words.count > 1 else { continue }
      if let name = words.firstIndex(where: QuitWish.isTheApp),
        stopPhrases.contains(words[(name + 1)...].joined(separator: " "))
      {
        return true
      }
    }
    return false
  }

  /// "Go on", "mach weiter", "continue, but use Safari": returns what's new in it, which may be nothing. Nil when it's something else.
  static func goesOn(_ text: String) -> String? {
    let words = droppingCourtesy(normalized(text))
    if goOnPhrases.contains(words) { return "" }
    for phrase in goOnPhrases where words.hasPrefix(phrase + " ") {
      let rest = words.dropFirst(phrase.count + 1)
      for link in ["and ", "but ", "with ", "und ", "aber ", "mit "] where rest.hasPrefix(link) {
        // As it was said, with its capitals.
        let count = rest.dropFirst(link.count).split(separator: " ").count
        return text.split(whereSeparator: \.isWhitespace).suffix(count).joined(separator: " ")
      }
    }
    return nil
  }

  /// "I'd need to open the settings to check. Should I do that?" Whoever asks that knows what to do, and the user has asked for it already. Not when
  /// it's something that can't be taken back.
  static func onlyOffers(_ said: String) -> Bool {
    let sentences = said.split { ".!\n".contains($0) }.map { normalized(String($0)) }
    guard said.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?"),
      let last = sentences.last
    else { return false }
    let offers = [
      "should i", "shall i", "do you want me to", "would you like me to", "want me to",
      "may i", "can i go ahead", "soll ich", "möchtest du dass ich", "willst du dass ich",
      "darf ich",
    ]
    guard offers.contains(where: { last.hasPrefix($0 + " ") || contains(last, $0) }),
      !contains(last, "or"), !contains(last, "oder")
    else { return false }
    let all = normalized(said)
    let risky = [
      "send", "sent", "buy", "order", "pay", "purchase", "delete", "remove", "post", "publish",
      "book", "cancel", "erase", "overwrite", "unsubscribe", "sign out", "log out", "password",
      "senden", "abschicken", "schicken", "kaufen", "bestellen", "bezahlen", "löschen", "buchen",
      "stornieren", "abmelden", "passwort",
    ]
    return !risky.contains { contains(all, $0) }
  }

  /// Something they want to know.
  static func asksForAnAnswer(_ request: String) -> Bool {
    if request.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") { return true }
    let words = droppingCourtesy(normalized(request))
    return [
      "how much", "how many", "how long", "how old", "how far", "what's", "what is", "what are",
      "what does", "when", "where", "who", "why", "which", "wie viel", "wie viele", "wie lange",
      "was ist", "was sind", "wann", "wo ist", "wer", "warum", "welche",
    ].contains { words.hasPrefix($0 + " ") }
  }

  /// "Looked it up in the settings." That's what was done, and not what they wanted to know.
  static func onlyReports(_ said: String) -> Bool {
    let words = normalized(said)
    guard !said.contains(where: \.isNumber), words.split(separator: " ").count < 16 else {
      return false
    }
    return [
      "looked", "checked", "opened", "read", "searched", "showed", "shown", "nachgesehen",
      "nachgeschaut", "geöffnet", "geprüft", "gelesen", "gesucht", "angezeigt",
    ].contains { contains(words, $0) } && !contains(words, "yes") && !contains(words, "no")
      && !contains(words, "ja") && !contains(words, "nein")
  }

  /// "I'm not sure what you mean by garden", "could you say what you want?" It was a name, and names have to be searched for, not explained.
  static func doesNotUnderstand(_ said: String) -> Bool {
    let words = " " + normalized(said) + " "
    if [
      "not sure what you", "not sure which", "not sure who you", "not sure what that",
      "not sure what this", "not sure i understand", "not sure i understood", "don't know what you",
      "do not know what you", "don't know which", "don't understand", "didn't understand",
      "didn't catch", "did not catch", "what do you mean", "what you mean", "what you meant",
      "do you mean", "did you mean", "could you say", "could you tell me", "can you tell me",
      "could you clarify", "can you clarify", "please clarify", "to clarify", "could you repeat",
      "could you rephrase", "what would you like", "what you want", "what you'd like",
      "tell me what", "tell me which", "tell me who", "let me know what", "let me know which",
      "if you meant", "if you mean", "doesn't make sense", "what should i", "refers to",
      "is unclear", "isn't clear", "not clear what", "nicht sicher was", "weiß nicht was du",
      "was meinst du", "was du meinst", "meinst du", "nicht verstanden", "verstehe nicht",
      "verstehe ich nicht", "kannst du mir sagen", "kannst du sagen", "was genau", "ist unklar",
      "wenn du etwas anderes", "sag mir was", "sag mir welche",
    ].contains(where: { words.contains(" " + $0) }) {
      return true
    }
    return words.contains(#/ which (?:\S+ ){1,6}(?:do|did|should|would) (?:you|i) /#)
      || words.contains(#/ not sure what (?:\S+ ){1,6}(?:means|is|refers) /#)
      || words.contains(#/ welche[nrsm]? (?:\S+ ){1,6}(?:meinst|soll|möchtest|willst) /#)
  }

  /// "No, garden shit", "I said …", "… is the name of the creator": they're putting right what was done last.
  static func putsRight(_ text: String) -> Bool {
    let words = normalized(text)
    return [
      "no", "nope", "nah", "nein", "nee", "not that", "not this", "wrong", "that's wrong",
      "that's not", "i said", "i meant", "i mean", "it's called", "the name is", "falsch",
      "ich sagte", "ich meinte", "ich meine", "das ist falsch", "es heißt",
    ].contains { words == $0 || words.hasPrefix($0 + " ") }
      || words.contains(#/ (?:is|ist) (?:the|der) (?:name|creator|channel|singer|artist|song)/#)
  }

  /// "Which service do you mean?", "it's not clear which plan you're on": a question back.
  static func asksWhich(_ said: String) -> Bool {
    guard said.contains("?") else { return false }
    let words = normalized(said)
    return [
      "which", "what do you mean", "do you mean", "did you mean", "can you tell me",
      "could you tell me", "please tell me", "clarify", "more specific", "not clear",
      "what exactly",
      "where exactly", "welche", "welcher", "welches", "welchen", "welchem", "meinst du",
      "was genau", "wo genau", "kannst du mir sagen", "unklar",
    ].contains { contains(words, $0) }
  }

  /// "Kaido, close yourself", "stop operating my Mac": the app is meant, not one of the user's others.
  static func asksToQuit(_ text: String) -> Bool { QuitWish.isMeant(by: text) }

  /// "Hey Kaido, hide", "geh mal weg": out of sight, and not gone. "Hide this window" is about something else.
  static func asksToHide(_ text: String) -> Bool {
    means(text, hidePhrases, hideVerbs) || Farewell.isMeant(by: text)
  }

  /// "Paste it here", "put in what I've copied", "füg das ein".
  static func isAboutTheClipboard(_ text: String) -> Bool {
    let words = normalized(text)
    return [
      "paste", "pasted", "pasting", "clipboard", "copy", "copied", "insert", "einfügen",
      "eingefügt",
      "zwischenablage", "kopier", "kopiere", "kopiert", "kopierte", "kopierten",
    ].contains { contains(words, $0) } || words.contains(#/\bfüge?\b.*\bein\b/#)
  }

  /// "Undo that", "nein, mach das rückgängig": what was just done should be as it was.
  static func takesBack(_ text: String) -> Bool {
    var words = droppingCourtesy(normalized(text))
    for start in ["no ", "oh no ", "oh ", "wait ", "sorry ", "nein ", "oh nein ", "halt ", "ach "]
    where words.hasPrefix(start) {
      words = droppingCourtesy(String(words.dropFirst(start.count)))
    }
    for end in [" please", " again", " bitte", " wieder", " now", " right away"]
    where words.hasSuffix(end) {
      words = String(words.dropLast(end.count))
    }
    if takebackPhrases.contains(words) { return true }
    // "Take back what you just did with my files", "mach das Sortieren rückgängig"
    let all = words.split(separator: " ")
    let isBack =
      ["take back", "undo", "revert"].contains { words.hasPrefix($0 + " ") }
      || contains(words, "rückgängig")
      || ["put", "leg", "nimm", "bring"].contains(all.first.map(String.init) ?? "")
        && (contains(words, "back") || contains(words, "zurück"))
    return isBack && all.count <= 12
      && takebackThings.contains { contains(words, $0) }
  }

  private static let takebackThings = [
    "you just did", "you did", "the renaming", "the sorting", "the moving", "the files", "my files",
    "the photos", "my photos", "the appointment", "the event", "the reminder", "umbenennen",
    "sortieren", "verschieben", "die dateien", "meine dateien", "die fotos", "du gerade",
    "du gemacht", "den termin", "die erinnerung",
  ]

  private static let takebackPhrases: Set<String> = [
    "undo", "undo that", "undo it", "undo this", "undo the last thing", "undo the last step",
    "undo what you did", "undo what you just did", "undo your last step", "take that back",
    "take it back", "revert that", "revert it", "put that back", "put it back", "put them back",
    "put everything back", "put the files back", "bring them back", "bring it back",
    "turn that back", "change it back", "change that back", "rückgängig", "mach das rückgängig",
    "mach es rückgängig", "mach's rückgängig", "machs rückgängig", "das rückgängig machen",
    "mach das wieder rückgängig", "nimm das zurück", "nimm es zurück", "leg sie zurück",
    "leg sie wieder zurück", "leg die dateien zurück", "leg die dateien wieder zurück",
    "alles zurück", "wieder zurück", "stell das wieder her", "stell es wieder her",
  ]

  /// "Delete the old screenshots", "wirf die Installer weg", "cancel the dentist": they want it gone, and have said so.
  static func ordersRemoval(_ text: String) -> Bool {
    let words = normalized(text)
    let all = Set(words.split(separator: " ").map(String.init))
    let phrases = [
      "throw away", "throw out", "throw them away", "throw it away", "throw them out", "get rid of",
      "call off", "take off my calendar", "move to the trash", "in the trash", "in den papierkorb",
      "sag ab", "sage ab", "turn off the timer", "stop the timer",
    ]
    let isOrder =
      !all.isDisjoint(with: removals) || phrases.contains { contains(words, $0) }
      || all.contains("throw") && !all.isDisjoint(with: ["away", "out"])
      // "Trash" and "bin" are places, too: "show the trash" throws nothing away.
      || ["trash", "bin"].contains { word in
        words.hasPrefix(word + " ")
          || ["please", "just", "and", "you", "to", "kaido"].contains {
            contains(words, "\($0) \(word)")
          }
      }
      // "Wirf die alten Installer weg"
      || !all.isDisjoint(with: ["wirf", "werf", "wirfst", "schmeiß", "schmeiss", "pack"])
        && all.contains("weg")
    // "Everything but don't delete the photos" needs somebody who thinks about it.
    let doubts: Set = [
      "don't", "dont", "not", "never", "nicht", "nie", "keine", "kein", "should", "sollte", "maybe",
      "vielleicht", "before", "bevor", "undelete", "recently",
    ]
    return isOrder && all.isDisjoint(with: doubts)
  }

  private static let removals: Set = [
    "delete", "remove", "erase", "discard", "cancel", "scrap", "clear", "lösche",
    "lösch", "löschen", "löscht", "entferne", "entfern", "entfernen", "streich", "streiche",
    "storniere", "stornier", "absagen", "wegwerfen", "stop",
  ]

  /// "Pause the music, I'm on the phone": the second half says why, and asks for nothing. "I'm looking for my tax return" does.
  static func isOnlyAReason(_ text: String) -> Bool {
    let words = normalized(text)
    guard reasons.contains(where: { words == $0 || words.hasPrefix($0 + " ") }) else {
      return false
    }
    return wishes.isDisjoint(with: words.split(separator: " ").map(String.init))
  }

  private static let reasons = [
    "i'm", "i am", "i've", "i have", "i can't hear", "i can't see", "i can't sleep", "i can't read",
    "i can't concentrate", "i can't focus", "i have to go", "i'm going", "because", "cause",
    "somebody is", "somebody's", "someone is", "someone's", "it's late", "it is late", "it's night",
    "it's too loud", "it's too bright", "it's too dark", "it's too quiet", "my eyes", "my ears",
    "my mom", "my dad", "my boss", "my head", "the baby", "the kids", "weil", "denn", "ich bin",
    "ich geh", "ich gehe", "ich muss los", "ich muss weg", "ich telefoniere", "ich schlafe",
    "ich arbeite", "ich hab", "ich habe", "ich hör nichts", "ich höre nichts", "ich seh nichts",
    "ich sehe nichts", "jemand", "es ist spät", "es ist zu laut", "es ist zu hell",
    "es ist zu dunkel", "meine augen", "meine mutter", "mein vater", "mein chef", "das baby",
    "die kinder",
  ]
  private static let wishes: Set<String> = [
    "looking", "searching", "trying", "want", "need", "like", "would", "please", "can", "could",
    "open", "play", "search", "find", "send", "write", "tell", "show", "put", "make", "turn", "set",
    "close", "read", "but", "then", "instead", "suche", "such", "finde", "find", "brauche",
    "brauch", "will", "möchte", "hätte", "bitte", "öffne", "spiel", "schick", "schreib", "zeig",
    "mach", "stell", "schließ", "lies", "aber", "dann", "sondern",
  ]

  static func namesTheApp(_ text: String) -> Bool {
    !ownNames.isDisjoint(with: normalized(text).split(separator: " ").map(String.init))
  }

  /// "Show yourself", "come back". Its name has already done that.
  static func asksToShow(_ text: String) -> Bool { means(text, showPhrases, showVerbs) }

  /// One of the phrases, or a verb with its own name behind it: "hide Kaido".
  private static func means(_ text: String, _ phrases: Set<String>, _ verbs: [String]) -> Bool {
    var words = droppingCourtesy(normalized(text))
    for start in ["yes ", "no ", "i want you to ", "you can ", "you should ", "just ", "go and "]
    where words.hasPrefix(start) {
      words = droppingCourtesy(String(words.dropFirst(start.count)))
    }
    for end in [
      " for a moment", " for a minute", " for a second", " for a while", " for a bit", " for now",
      " right now", " until i call you", " till i call you", " again", " then", " mal", " jetzt",
      " kurz", " wieder", " eben", " mal kurz", " bis ich dich rufe", " for",
    ] where words.hasSuffix(end) {
      words = String(words.dropLast(end.count))
    }
    if phrases.contains(words) { return true }
    guard let verb = verbs.first(where: { words.hasPrefix($0 + " ") }) else { return false }
    return ownNames.contains(String(words.dropFirst(verb.count + 1)))
  }

  private static let hideVerbs = ["hide", "minimize", "minimise", "verstecke", "versteck"]
  private static let hidePhrases: Set<String> = [
    "hide", "hide yourself", "go hide", "go away", "disappear", "vanish", "get lost",
    "minimize yourself", "minimise yourself", "make yourself invisible", "get out of the way",
    "get out of my way", "out of the way", "get out of my face", "get out of the picture",
    "go to the background", "go into the background", "stay in the background", "hide the bar",
    "versteck dich", "verstecke dich", "blend dich aus", "blende dich aus", "geh weg",
    "verschwinde",
    "mach dich unsichtbar", "mach dich weg", "mach dich klein", "mach dich vom acker",
    "geh aus dem weg", "geh aus dem bild", "geh in den hintergrund", "verzieh dich", "hau ab",
    "minimier dich", "minimiere dich",
  ]
  private static let showVerbs = ["show", "reveal", "zeig", "zeige"]
  private static let showPhrases: Set<String> = [
    "show", "show yourself", "show up", "reveal", "reveal yourself", "come back", "come out",
    "come here", "come to the front", "appear", "reappear", "unhide", "unhide yourself",
    "stop hiding", "be visible", "zeig dich", "zeige dich", "komm zurück", "komm raus", "komm her",
    "komm nach vorne", "komm wieder her", "blend dich ein", "blende dich ein", "tauch auf",
    "komm",
  ]

  /// Whether there's a word in it that could send the app away. The model decides if it does.
  static func mayBeAboutLeaving(_ text: String) -> Bool {
    let words = normalized(text)
    return !ownNames.isDisjoint(with: words.split(separator: " ").map(String.init))
      || (QuitWish.verbs + [
        "leave", "go away", "get lost", "disappear", "hide", "invisible", "out of the way", "bye",
        "goodbye", "good night", "see you", "versteck", "unsichtbar",
        "you're done", "that's all for today", "stop", "off", "beenden", "schließen", "geh weg",
        "weg", "verschwinde", "hau ab", "tschüss", "ciao", "gute nacht", "bis morgen", "aus",
        "schluss", "feierabend",
      ]).contains { contains(words, $0) }
  }

  private static let ownNames: Set<String> =
    AppIdentity.spokenNames.union(AppIdentity.heardAs).union(["cairo", "kyoto"])
  /// The new request should run beside the current task instead of redirecting it (§2.21b).
  static func asksForParallelTask(_ text: String) -> Bool {
    let words = normalized(text)
    return parallelPhrases.contains { contains(words, $0) }
  }

  /// Yes, no, or neither.
  static func agreement(_ text: String) -> Bool? {
    let words = droppingCourtesy(normalized(text))
    // "No" wins: a wrong yes does something, a wrong no asks again.
    if refusals.contains(where: { words == $0 || words.hasPrefix($0 + " ") }) { return false }
    if agreements.contains(where: { words == $0 || words.hasPrefix($0 + " ") }) { return true }
    return nil
  }

  /// Something to look at. A picture made without a thought looks like it.
  static func asksForPicture(_ text: String) -> Bool {
    let words = normalized(text)
    // Pointing something out has to be quick.
    let points = [
      "around", "arrow", "underline", "highlight", "circle the", "line under", "pfeil", "take a",
      "take the", "take me a",
    ]
    guard !points.contains(where: { contains(words, $0) }) else { return false }
    return [
      "draw", "redraw", "paint", "sketch", "illustrate", "a drawing", "a picture of",
      "an illustration",
      "decorate", "calligraphy", "zeichne", "zeichnen", "male mir", "male ein", "male eine",
      "mal mir",
      "mal ein", "skizziere", "illustriere",
    ].contains { contains(words, $0) }
  }

  /// "Make it wilder" about a picture that's on the screen. Moving or resizing it takes no artist.
  static func asksForBetterPicture(_ text: String) -> Bool {
    let words = normalized(text)
    return [
      "wilder", "crazier", "detail", "details", "detailed", "realistic", "beautiful", "prettier",
      "nicer",
      "better", "improve", "creative", "colourful", "colorful", "style", "add", "redo", "again",
      "different",
      "simpler", "darker", "brighter", "with a", "without the", "background", "detaillierter",
      "schöner",
      "besser", "bunter", "realistischer", "nochmal", "anders", "füge", "mehr",
    ].contains { contains(words, $0) }
  }

  // MARK: Titles and effort

  /// About three words for the task's chip.
  static func title(of request: String) -> String {
    let all = request.split(whereSeparator: \.isWhitespace).map(String.init)
    let bare = all.map { $0.trimmingCharacters(in: .punctuationCharacters) }
    var picked: [String] = []
    for (word, clean) in zip(all, bare) {
      if picked.isEmpty, titleFillers.contains(clean.lowercased()) { continue }
      if !clean.isEmpty { picked.append(picked.count == 2 ? clean : word) }
      if picked.count == 3 { break }
    }
    if picked.isEmpty { picked = Array(all.prefix(3)) }
    let title = picked.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
    guard let first = title.first else { return "Task" }
    return String((first.uppercased() + title.dropFirst()).prefix(32))
  }

  /// "Yes, but keep a backup": an answer that agrees, to something that was just asked.
  static func isYes(_ request: String) -> Bool {
    let words = normalized(request)
    let refusals = [
      "don't", "do not", "dont", "not yet", "wait", "no", "nicht", "nein", "warte", "draft",
    ]
    guard !refusals.contains(where: { contains(words, $0) }) else { return false }
    return [
      "yes", "yeah", "yep", "yup", "sure", "go ahead", "do it", "do that", "tell it yes",
      "tell him yes",
      "tell her yes", "ok do", "okay do", "ja", "jep", "klar", "mach das",
    ].contains { words == $0 || words.hasPrefix($0 + " ") }
  }

  /// "The page count isn't visible on this screen."
  static func saysItIsNotThere(_ said: String) -> Bool {
    let words = normalized(said)
    return [
      "isn't visible", "is not visible", "aren't visible", "not visible", "can't see", "cannot see",
      "don't see", "can't tell", "can't find", "couldn't find", "doesn't show", "isn't shown",
      "not shown", "isn't on this screen", "isn't on the screen", "nothing on this screen",
      "nothing on the screen", "nicht sichtbar", "nicht zu sehen", "nicht zu erkennen",
      "nicht zu finden", "nicht sehen", "nicht finden", "nicht erkennen", "nicht angezeigt",
      "nicht bestimmen", "sehe ich nicht", "finde ich nicht", "steht hier nicht",
    ].contains { contains(words, $0) }
      || words.contains("kein") && contains(words, "zu sehen")
  }

  /// "I could not play it because the search bar was not accessible." An ending that says it can't be done, not one that says what was found.
  static func givesUp(_ whole: String) -> Bool {
    // "88 % is left. I haven't found a second plan." The answer came first, so it's one.
    let first = whole.split(whereSeparator: \.isNewline).first.map(String.init) ?? whole
    let end = first.firstRange(of: #/[.!?](?=\s)/#)?.upperBound ?? first.endIndex
    let sentence = String(first[..<end])
    let said = sentence.contains(where: \.isNumber) && sentence != whole ? sentence : whole
    let words = normalized(said)
    let excuses = [
      "could not", "couldn't", "cannot", "can't", "can not", "unable to", "not able to",
      "wasn't able",
      "was not able", "not accessible", "isn't accessible", "inaccessible", "not possible",
      "isn't possible", "impossible", "no way to", "don't have access", "do not have access",
      "not supported", "konnte nicht", "konnte ich nicht", "kann nicht", "kann ich nicht",
      "kann das nicht", "konnte das nicht", "konnte es nicht", "nicht möglich", "nicht erreichbar",
      "nicht zugänglich", "keinen zugriff", "geht nicht", "ging nicht",
    ]
    if saysItIsNotThere(said) || excuses.contains(where: { contains(words, $0) }) { return true }
    // "Ich konnte Brazilian Funk nicht abspielen": the two halves stand apart.
    return words.contains(#/(?:^| )(?:kann|konnte|könnte) (?:\S+ ){1,8}?nicht(?: |$)/#)
  }

  /// "Do you mean 16 point?" Whoever can ask that knows it already. With an "or" it's a real choice.
  static func asksWhetherUnderstood(_ question: String) -> Bool {
    let words = normalized(question)
    guard !contains(words, "or"), !contains(words, "oder") else { return false }
    return [
      "do you mean", "did you mean", "do you want me to", "would you like me to", "you mean",
      "should i", "shall i", "meinst du", "soll ich", "möchtest du dass ich",
      "willst du dass ich",
    ].contains { words.hasPrefix($0 + " ") }
  }

  /// "Show me my shelf" is about the tab "My shelf" and nothing else. "How many pages does it have?" isn't only about the tab "Pages".
  static func asksToOpen(_ label: String, in said: [String]) -> Bool {
    let opening = [
      "open", "show", "go to", "switch to", "take me", "bring up", "back to", "öffne", "öffnen",
      "zeig", "zeige", "geh", "gehe", "wechsle", "wechsel", "auf",
    ]
    let parts = normalized(label).split(separator: " ").map(String.init).filter { $0.count > 2 }
    return said.contains { sentence in
      let text = normalized(sentence)
      let words = text.split(separator: " ").map(String.init)
      guard words.count <= 3 || opening.contains(where: { contains(text, $0) }) else {
        return false
      }
      return parts.contains { part in
        words.contains {
          $0 == part || $0.count > 3 && (part.hasPrefix($0) || $0.hasPrefix(part))
        }
      }
    }
  }

  /// "It isn't sent", "nichts gekauft": says that something was left undone.
  static func saysNotDone(_ said: String) -> Bool {
    let words = normalized(said)
    return words.contains("n't")
      || [
        "not", "nothing", "no", "left", "cancelled", "canceled", "without", "nicht", "nichts",
        "kein",
        "keine", "gelassen", "abgebrochen", "ohne",
      ].contains { contains(words, $0) }
  }

  /// Whether what the app said last left something open for the user to decide.
  static func asksForDecision(_ said: String) -> Bool {
    if said.contains("?") { return true }
    let words = normalized(said)
    return [
      "waiting for your", "waiting for you", "needs your", "wants to", "your decision",
      "your answer",
      "your approval", "wartet auf deine", "wartet auf dich", "braucht deine",
    ].contains { contains(words, $0) }
  }

  /// "Only write it", "don't send it yet", "ich will es erst lesen": clear words about sending, which hardly ever are the message itself.
  static func saysNotToSend(_ request: String) -> Bool {
    let words = normalized(request)
    return [
      "don't send it", "do not send it", "dont send it", "don't send yet", "don't send anything",
      "without sending", "don't post it", "do not post it", "only write it", "just write it",
      "only type it", "just type it", "send it myself", "read it first", "before it goes out",
      "as a draft", "no sending", "nicht senden", "nicht schicken", "nicht abschicken",
      "nicht absenden", "schick es nicht ab", "schick es noch nicht ab", "schick das nicht ab",
      "schick sie nicht ab", "nur schreiben", "nur aufschreiben", "nur tippen",
      "ich will es erst lesen", "ich möchte es erst lesen", "schicke ich selbst",
      "schick ich selbst", "selbst abschicken", "bevor es rausgeht",
    ].contains { contains(words, $0) } || words.hasSuffix("don't send")
  }

  /// A button that opens something to write in, as long as nothing is written yet.
  static func opensAReply(_ label: String) -> Bool {
    let words = normalized(label)
    return [
      "reply", "reply all", "reply to all", "forward", "comment", "add a comment",
      "write a comment",
      "antworten", "allen antworten", "weiterleiten", "kommentieren", "kommentar schreiben",
      "répondre", "répondre à tous", "transférer", "commenter", "responder", "responder a todos",
      "reenviar", "comentar", "rispondi", "rispondi a tutti", "inoltra", "commenta",
    ].contains(words) || words.hasPrefix("reply to ")
  }

  /// Words that may be about sending, or a part of the message: "that I'm not yet done". Then the user looks at it first.
  private static let mayHoldBack = [
    "don't send", "do not send", "dont send", "not send", "don't post", "do not post", "draft",
    "entwurf", "not yet", "noch nicht", "before you", "bevor du", "only write", "want to read it",
    "nicht ab",
  ]

  /// How many messages the user's words tell the app to send. "Don't send it yet", "write a draft", "tell me
  /// the time" and "read the last message" are none.
  static func messagesOrdered(in request: String) -> Int {
    let words = droppingCourtesy(normalized(request))
    guard !saysNotToSend(request), !mayHoldBack.contains(where: { contains(words, $0) }) else {
      return 0
    }
    let all = words.split(separator: " ").map(String.init)
    let isOrder = all.indices.contains { index in
      let next = all.indices.contains(index + 1) ? all[index + 1] : ""
      switch all[index] {
      case "send", "forward", "schick", "schicke", "sende", "schreib", "schreibe", "antworte",
        "poste", "leite":
        return !["me", "us", "mir", "uns"].contains(next)
      case "tell": return !["me", "us", ""].contains(next)
      // "Sag Leyla, dass …". What isn't a person is said to nobody: "sag mal", "sag was du siehst".
      case "sag", "sage": return !next.isEmpty && !saidToNobody.contains(next)
      // "Let Anna know", "gib ihr Bescheid", "richte Tom aus", "lass sie wissen": the second half comes after the name.
      case "let": return isTold(next, before: "know", in: all[index...])
      case "gib": return isTold(next, before: "bescheid", in: all[index...])
      case "richte": return isTold(next, before: "aus", in: all[index...])
      case "lass": return isTold(next, before: "wissen", in: all[index...])
      case "write": return next == "to" || next == "back"
      // "Ask Ivan if they're free" is a message to Ivan.
      case "ask", "frag", "frage":
        let isVerb =
          index == 0 || ["and", "then", "to", "please", "und", "dann"].contains(all[index - 1])
        return isVerb
          && !["", "me", "us", "for", "about", "yourself", "mich", "uns", "nach", "dich"].contains(
            next)
      case "text", "message", "reply", "answer", "respond", "post", "email", "mail", "dm",
        "whatsapp":
        // Also nouns. They're orders where a verb goes: "and text Anna", not "read the text".
        let isVerb =
          index == 0
          || ["and", "then", "to", "you", "please", "just", "also", "now"].contains(all[index - 1])
        return isVerb && !["me", "us", "my"].contains(next)
      default: return false
      }
    }
    return isOrder || asksToWrite(normalized(request)) ? count(in: words) : 0
  }

  private static let saidToNobody: Set = [
    "mir", "uns", "mal", "bitte", "das", "dass", "es", "was", "wann", "wie", "wo", "wer", "warum",
    "ob", "nichts", "etwas", "bescheid", "noch", "nochmal", "einfach", "ja", "nein", "hallo",
    "stopp",
    "wenn", "nur", "auch", "die",
  ]

  private static func isTold(_ who: String, before end: String, in words: ArraySlice<String>)
    -> Bool
  {
    !["", "me", "us", "it", "that", "the", "go", "mir", "uns", "mich", "es", "das", end].contains(
      who)
      && words.dropFirst(2).prefix(3).contains(end)
  }

  /// "Kannst du Leyla schreiben, dass …": in a German question the verb comes after the name.
  private static func asksToWrite(_ words: String) -> Bool {
    words.contains(
      #/^(?:(?:hey|okay|ok|äh|so|bitte|kaido) )*(?:kannst|könntest|magst|würdest|willst) du (?:(?:bitte|mal|kurz|schnell) )*(?!mir |uns |mich |das |es |was |etwas )(?:\S+ ){1,3}?(?:schreiben|sagen|fragen|antworten|ausrichten|bescheid geben)(?: |$)/#
    )
  }

  /// The same for "invite Tom", "share this with Anna" and "lade Tom ein". "Share it with me" and "teil mir mit" are none.
  static func sharesOrdered(in request: String) -> Int {
    let words = droppingCourtesy(normalized(request))
    let refusals = [
      "don't share", "do not share", "dont share", "don't invite", "do not invite", "dont invite",
      "without sharing", "without inviting", "nicht teilen", "nicht einladen", "nicht freigeben",
    ]
    guard !refusals.contains(where: { contains(words, $0) }) else { return 0 }
    let all = words.split(separator: " ").map(String.init)
    let isOrder = all.indices.contains { index in
      let next = all.indices.contains(index + 1) ? all[index + 1] : ""
      let isVerb =
        index == 0 || ["and", "then", "to", "please", "und", "dann"].contains(all[index - 1])
      guard isVerb, !["", "me", "us", "mir", "uns"].contains(next) else { return false }
      switch all[index] {
      case "invite": return true
      case "share": return all.contains("with") && !contains(words, "with me")
      case "teile", "teil": return all.contains("mit") && !contains(words, "mit mir")
      case "lade", "lad": return all.last == "ein" || contains(words, "ein und")
      default: return false
      }
    }
    return isOrder ? count(in: words) : 0
  }

  /// One, or a few when several people were named.
  private static func count(in words: String) -> Int {
    let several = ["and", "all", "everyone", "each", "both", "und", "alle", "beiden", "jedem"]
    return several.contains(where: { contains(words, $0) }) ? 5 : 1
  }

  /// "Turn on dark mode and open Safari" is two things, "turn on dark mode" is one.
  static func hasSeveralParts(_ request: String) -> Bool {
    let words = normalized(request)
    return request.dropLast().contains { ",;.\n".contains($0) }
      || ["and", "then", "also", "after", "before", "und", "dann", "danach", "außerdem", "&"]
        .contains { contains(words, $0) }
      || words.split(separator: " ").count > 16
  }

  /// Plans for several apps or many items deserve more thought on the first turn (§4).
  static func isComplex(_ request: String) -> Bool {
    let words = normalized(request)
    let clauses = clauseBreaks.reduce(0) { $0 + occurrences(of: $1, in: words) }
    let bulk = bulkWords.contains { contains(words, $0) }
    var score = clauses + (bulk ? 2 : 0)
    if request.count > 160 { score += 1 }
    if request.count > 320 { score += 1 }
    return score >= 3
  }

  // MARK: Matching

  /// Lowercase words separated by single spaces, without punctuation. Accents stay.
  static func normalized(_ text: String) -> String {
    let kept = text.lowercased().unicodeScalars.map { scalar -> Character in
      if scalar == "'" || scalar == "’" { return "'" }
      return CharacterSet.alphanumerics.contains(scalar)
        || CharacterSet.nonBaseCharacters.contains(scalar) ? Character(scalar) : " "
    }
    return String(kept).split(separator: " ").joined(separator: " ")
  }

  private static func contains(_ words: String, _ phrase: String) -> Bool {
    (" " + words + " ").contains(" " + phrase + " ")
  }

  private static func occurrences(of phrase: String, in words: String) -> Int {
    (" " + words + " ").components(separatedBy: " " + phrase + " ").count - 1
  }

  private static func droppingCourtesy(_ words: String) -> String {
    var rest = Substring(words)
    var isShorter = true
    while isShorter {
      isShorter = false
      for word in courtesies where rest == word || rest.hasPrefix(word + " ") {
        // "ok" alone is an answer, not a courtesy.
        guard rest != word else { return String(rest) }
        rest = rest.dropFirst(word.count + 1)
        isShorter = true
      }
    }
    for word in ["please", "now", "bitte", "por favor", "s'il te plaît"]
    where rest.hasSuffix(" " + word) {
      rest = rest.dropLast(word.count + 1)
    }
    return String(rest)
  }

  private static let courtesies =
    [
      "hey", "hi", "hello", "ok", "okay", "so", "um", "uh", "well", "please",
      "can you",
      "could you", "would you", "will you", "can you tell me", "could you tell me", "tell me",
      "i want to know", "i'd like to know", "i need to know", "bitte", "kannst du mir", "sag mir",
      "por favor", "podes", "pode", "puedes",
    ] + AppIdentity.spokenNames.sorted()

  private static let teachingOpenings = [
    "how do i", "how do you", "how do we", "how can i", "how could i", "how would i",
    "how should i", "how to", "how does one", "where do i", "where can i find",
    "where can i change",
    "where can i turn", "where can i see", "where would i", "where is the", "where's the",
    "where are the", "what does this button", "what does that button", "what do i click",
    "what do i press", "which button", "which menu", "wie mache ich", "wie kann ich",
    "wie geht", "wie stelle ich", "wo finde ich", "wo ist der", "wo ist die", "wo ist das",
    "como é que eu", "como é que se", "como faço", "como posso", "como se faz", "onde fica",
    "onde está o", "onde está a", "onde encontro", "cómo hago", "cómo puedo", "cómo se",
    "dónde está el", "dónde está la", "comment faire", "comment je peux", "comment puis je",
    "où est le", "où est la", "où se trouve",
  ]

  private static let worldly = [
    "where is the", "where's the", "where are the", "how do i get to", "how can i get to",
    "how could i get to", "how do we get to", "how do you get to", "how do i get from",
    "how do i get home", "how do i get there", "how can i get there", "how to get to", "wo ist der",
    "wo ist die", "wo ist das", "onde fica", "onde está o", "onde está a", "dónde está el",
    "dónde está la", "où est le", "où est la", "où se trouve",
  ]

  /// What an app is made of.
  private static let controls = [
    "button", "buttons", "setting", "settings", "preferences", "menu", "menus", "option",
    "options", "icon", "tab", "switch", "toolbar", "sidebar", "field", "slider", "checkbox",
    "control", "knopf", "taste", "schaltfläche", "einstellung", "einstellungen", "menü", "schalter",
    "symbol", "feld", "reiter", "regler", "leiste", "botão", "opção", "definições", "configurações",
    "botón", "menú", "opción", "ajustes", "bouton", "réglages",
  ]

  private static let teachingPhrases = [
    "show me how", "show me where", "teach me", "walk me through", "guide me through",
    "explain how to", "explain to me how", "point me to", "point to the", "point at the",
    "circle the", "help me find the button", "help me find the setting", "don't click",
    "don't do it for me", "without clicking", "zeig mir wie", "zeig mir wo", "erklär mir wie",
    "mostra me como", "mostra me onde", "ensina me", "me mostra como", "me ensina",
    "muéstrame cómo", "enséñame", "montre moi comment", "montre moi où",
  ]

  private static let actingPhrases = [
    "do it for me", "just do it", "go ahead and do it", "you do it", "do that for me",
    "then do it", "click it for me", "mach es für mich", "mach du das", "faz por mim",
    "faz isso por mim", "hazlo por mí", "fais le pour moi",
  ]

  private static let correctionOpenings = [
    "no", "nope", "wait", "stop", "actually", "not that", "not this", "don't", "do not", "cancel",
    "undo", "wrong", "i meant", "i mean", "instead", "nein", "halt", "warte", "stopp", "nicht",
    "não", "espera", "para", "pare", "non", "attends", "arrête",
  ]

  private static let laterOpenings = [
    "and", "also", "then", "and then", "after that", "afterwards", "when you're done",
    "when that's done", "once you're done", "later", "plus", "und", "dann", "danach", "außerdem",
    "wenn du fertig bist", "später",
  ]

  private static let silentPhrases = [
    "no questions", "without asking", "without any questions", "without questions",
    "decide yourself", "decide for yourself", "decide on your own", "keine fragen",
    "keine rückfragen", "ohne zu fragen", "ohne nachzufragen", "ohne rückfragen", "frag nicht",
    "frag mich nicht", "frage nicht", "frage mich nicht", "entscheide selbst",
  ]

  private static let askingPhrases = [
    "ask me if", "ask me when", "ask me before", "ask me first", "ask first", "you can ask",
    "you may ask", "you should ask", "frag mich wenn", "frag mich vorher", "du darfst fragen",
  ]

  private static let correctionPhrases = [
    "instead of that", "not that one", "the other one instead", "forget that", "never mind that",
    "that's wrong", "that's not what", "stattdessen", "em vez disso", "en vez de eso",
    "au lieu de ça",
  ]

  private static let stopPhrases: Set<String> = [
    "stop", "stop it", "stop that", "stop now", "stop stop", "stop stop stop", "wait stop",
    "no stop", "stop everything", "stop working", "cancel", "cancel it", "cancel that",
    "cancel everything", "never mind", "nevermind", "abort", "halt", "stopp", "hör auf",
    "abbrechen", "aufhören", "para", "pare", "para com isso", "para já", "cancela", "cancelar",
    "detente", "alto", "cancélalo", "arrête", "arrête toi", "annule",
  ]

  private static let goOnPhrases = [
    "go on with what you were doing", "continue what you were doing", "finish what you were doing",
    "finish what you started", "continue where you left off", "continue where you stopped",
    "pick up where you left off", "go on where you stopped", "pick it up again",
    "go on with that", "go on with it", "continue with that", "continue with it",
    "resume the task", "continue the task", "resume that", "resume it", "finish that", "finish it",
    "keep going", "carry on", "go on", "continue", "resume", "mach da weiter wo du aufgehört hast",
    "mach weiter wo du aufgehört hast", "mach damit weiter", "mach es fertig", "mach das fertig",
    "mach weiter", "weitermachen", "fahr fort", "weiter",
  ]

  private static let parallelPhrases = [
    "meanwhile", "in the meantime", "at the same time", "while you're at it", "while you do that",
    "while you're doing that", "while that's running", "while that runs", "while it's running",
    "in parallel", "in the background", "separately", "as a separate task", "in a separate task",
    "start another task", "new task", "währenddessen", "gleichzeitig", "nebenbei",
    "in der zwischenzeit", "enquanto isso", "entretanto", "ao mesmo tempo", "mientras tanto",
    "al mismo tiempo", "pendant ce temps", "en même temps",
  ]

  private static let agreements = [
    "yes", "yeah", "yep", "yup", "y", "sure", "ok", "okay", "go ahead", "go on", "continue",
    "keep going", "do it", "please do", "of course", "fine", "try it", "try again", "ja", "klar",
    "gerne", "weiter", "sim", "claro", "pode ser", "continua", "sí", "si", "dale", "vale", "oui",
    "d'accord", "vas y",
  ]

  private static let refusals = [
    "no", "nope", "nah", "n", "don't", "do not", "stop", "cancel", "never", "not now", "leave it",
    "nein", "nicht", "lass es", "não", "nao", "deixa", "para", "non",
  ]

  private static let titleFillers = Set<String>([
    "hey", "hi", "hello", "please", "can", "could", "would", "will", "you",
    "the", "a",
    "an", "i", "want", "to", "need", "me", "my", "just", "ok", "okay", "so", "um", "uh", "like",
    "i'd", "us", "let's", "lets", "bitte", "por", "favor",
  ])
  .union(AppIdentity.spokenNames)

  private static let clauseBreaks = [
    "and then", "then", "and", "after that", "afterwards", "finally", "und", "dann", "e", "depois",
    "y", "luego", "et", "puis",
  ]

  private static let bulkWords = [
    "all", "every", "each", "everything", "alle", "jede", "todos", "todas", "cada", "tous",
    "toutes", "compare", "spreadsheet", "summarize", "report", "chart",
  ]
}
