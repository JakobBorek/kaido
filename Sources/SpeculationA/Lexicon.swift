import Foundation

/// The words the grammar knows, in English, German and French.
///
/// It only has to recognize how a request is built, not what it means. A word that's missing here makes
/// Wingsuit wait for the end of the sentence, which is slower but never wrong.
enum Lexicon {
  /// What a verb asks for.
  struct Verb {
    enum Kind {
      /// Opens an app, a page or a thing.
      case open
      /// Harmless, needs something it applies to: "search for hotels".
      case act
      /// Harmless and complete on its own: "scroll", "reload".
      case alone
      /// What follows is content to write down, whatever it says.
      case dictate
      /// Has consequences. Only ever from a finished sentence.
      case risky
    }
    var kind: Kind
    /// Words of the verb, as in "look up".
    var length: Int
  }

  /// Longest match first, so "look up" wins over "look".
  static func verb(in words: ArraySlice<Token>) -> Verb? {
    for length in stride(from: min(3, words.count), through: 1, by: -1) {
      let phrase = words.prefix(length).map(\.key).joined(separator: " ")
      if let kind = verbs[phrase] { return Verb(kind: kind, length: length) }
    }
    return nil
  }

  private static let verbs: [String: Verb.Kind] = {
    var result: [String: Verb.Kind] = [:]
    func add(_ kind: Verb.Kind, _ list: String) {
      for verb in list.split(separator: ",") {
        result[verb.trimmingCharacters(in: .whitespacesAndNewlines)] = kind
      }
    }
    add(
      .open,
      "open, open up, launch, fire up, start, start up, run, switch to, go to, bring up, pull up, jump to"
    )
    add(
      .open,
      "öffne, offne, öffnen, starte, wechsle zu, geh zu, gehe zu, ouvre, ouvrez, lance, va sur, va dans"
    )
    add(
      .act,
      """
      search, search for, look for, look up, look at, look through, find, attach, reply all to, google, check, show, show me, get, get me, read, \
      play, list, count, compare, add, make, create, set, set up, turn, turn on, turn off, turn up, \
      turn down, change, move, copy, select, highlight, mark, circle, draw, click, click on, press, \
      tap, choose, pick, put, drag, sort, rename, summarize, translate, calculate, convert, export, \
      import, save, download, print, watch, connect, enable, disable, increase, decrease, resize, \
      rotate, crop, zoom, zoom in on, scroll to, insert, format, fill, fill in, fill out, organize, \
      group, filter, collect, gather, take, tell me, give me, explain, help me, work out, figure out, \
      navigate to, visit, minimize, maximize, continue, prepare, plan, schedule, \
      draft, research, merge, split, replace, use, open the file, paste, cut, edit, update, build, \
      design, paint, sketch, underline, annotate, label, point to, point at, walk me through, \
      remind me
      """)
    add(
      .act,
      """
      suche, such, suche nach, such nach, finde, zeig, zeige, zeig mir, spiel, spiele, lies, prüfe, \
      vergleiche, erstelle, mach, mache, stell, stelle, kopiere, sortiere, übersetze, rechne, \
      speichere, lade, füge, klick, klicke, markiere, zeichne, sammle, schau, schau nach
      """)
    add(
      .act,
      """
      cherche, trouve, montre, montre moi, joue, lis, compare, crée, fais, mets, copie, trie, \
      traduis, calcule, enregistre, télécharge, ajoute, clique, clique sur, sélectionne, dessine
      """)
    add(
      .alone,
      """
      scroll, scroll up, scroll down, reload, refresh, go back, go forward, zoom in, zoom out, mute, \
      unmute, pause, resume, take a screenshot, new tab, new window, full screen, scroll weiter, \
      lade neu, scrolle, geh zurück, zurück, recharge, défile, reviens
      """)
    add(
      .dictate,
      """
      type, write, write down, dictate, say, note, note down, enter, jot down, reply, reply with, \
      answer, respond, respond with, title it, call it, name it, caption, schreib, schreibe, tippe, \
      notiere, antworte, sag, diktiere, écris, tape, note que, réponds, dis
      """)
    add(
      .risky,
      """
      send, email, mail, text, message, forward, post, publish, tweet, share, submit, delete, remove, \
      erase, trash, clear, empty, wipe, format the disk, buy, purchase, order, book, reserve, pay, \
      pay for, transfer, donate, subscribe, unsubscribe, sign, sign up, confirm, accept, agree, \
      approve, install, uninstall, quit, close, exit, kill, force quit, shut down, restart, reboot, \
      log out, sign out, cancel, stop, undo, discard, overwrite, archive, block, report, invite, \
      call, dial, facetime, allow, grant, deny, reset, revoke, hang up, leave, check out, checkout
      """)
    add(
      .risky,
      """
      sende, send, schick, schicke, reserviere, buch, lösche, losche, entferne, kaufe, kauf, bestelle, bestell, buche, \
      bezahle, zahle, überweise, teile, veröffentliche, leere, beende, schließe, schliesse, \
      installiere, deinstalliere, starte neu, ruf, rufe, anrufen, kündige, envoie, envoyez, supprime, \
      efface, achète, commande, réserve, paie, paye, partage, publie, vide, quitte, ferme, installe, \
      désinstalle, redémarre, appelle, annule
      """)
    return result
  }()

  /// In front of a request, without changing it.
  static let courtesies: [[String]] = phrases(
    """
    um, uh, uhm, erm, hmm, hm, ah, oh, okay, ok, so, well, right, alright, hey, hi, hello, wingsuit, \
    please, now, just, quickly, maybe, basically, let me think, let me see, let's see, you know, \
    can you, could you, would you, will you, can you please, could you please, would you please, \
    would you mind, i want you to, i want to, i need you to, i need to, i'd like you to, i'd like to, \
    i would like you to, i would like to, i wanna, let's, lets, go ahead and, try to, first, \
    first of all, to start, i think, like, \
    ähm, äh, also, bitte, mal, kannst du, könntest du, kannst du bitte, ich möchte, ich will, \
    zuerst, als erstes, \
    euh, alors, bon, s'il te plaît, s'il vous plaît, peux tu, peux-tu, tu peux, pourrais-tu, \
    je veux, je voudrais, d'abord
    """)

  /// At the end, without changing anything either.
  static let farewells: [[String]] = phrases(
    """
    please, thanks, thank you, for me, right now, now, quickly, real quick, bitte, danke, merci, \
    s'il te plaît, s'il vous plaît, um, uh, okay, ok
    """)

  /// Wait for the whole sentence: it may mean the opposite of how it starts.
  static let negations: [[String]] = phrases(
    """
    don't, do not, dont, never, not, no need to, stop, without, avoid, nicht, kein, keine, niemals, \
    ne, n', pas, jamais, sans
    """)
  static let conditions: [[String]] = phrases(
    """
    if, unless, when, whenever, once, until, before, after, while, as soon as, in case, provided, \
    only if, except, wenn, falls, sobald, bevor, nachdem, solange, bis, außer, si, quand, lorsque, \
    dès que, avant, après, sauf
    """)
  static let questions: [[String]] = phrases(
    """
    what, what's, whats, who, who's, where, where's, when's, why, how, how's, which, whose, is, are, \
    was, were, does, do you, do i, did, has, have you, should, am i, was ist, wer, wo, warum, wie, \
    welche, welcher, welches, ist, sind, hat, gibt es, que, quel, quelle, quels, qui, où, pourquoi, \
    comment, est-ce, combien, y a-t-il
    """)

  /// Pressing one of these does what it says.
  static let buttonVerbs: Set<String> = [
    "click", "click on", "press", "tap", "choose", "select", "pick", "klick", "klicke", "clique",
    "clique sur", "sélectionne",
  ]

  /// Turns a harmless verb into something with consequences: "move it to the trash".
  static let gravity: Set<String> = [
    "trash", "bin", "papierkorb", "corbeille", "password", "passwords", "passwort", "firewall",
    "filevault", "permission", "permissions", "payment", "checkout", "purchase", "cart", "everyone",
    "publicly", "vpn", "encryption", "admin",
  ]

  /// Whether a harmless verb does something with consequences here.
  static func isGrave(_ verb: ArraySlice<Token>, _ object: ArraySlice<Token>) -> Bool {
    if object.contains(where: { gravity.contains($0.key) }) { return true }
    guard buttonVerbs.contains(verb.map(\.key).joined(separator: " ")) else { return false }
    return object.indices.contains { self.verb(in: object[$0...])?.kind == .risky }
  }

  /// Wherever they stand, they replace what was said: "Chrome instead".
  static let replacements: Set<String> = ["instead", "stattdessen", "plutôt"]

  /// Starts a correction.
  static let corrections: [[String]] = phrases(
    """
    no, nope, no wait, wait, wait no, actually, actually no, sorry, i mean, i meant, or rather, \
    rather, scratch that, never mind, nevermind, forget that, not that, make that, on second thought, \
    correction, oops, nein, nee, warte, halt, ich meine, ich meinte, doch lieber, lieber, \
    vergiss das, quatsch, non, attends, plutôt, je veux dire, pardon, en fait
    """)

  /// Always starts something new.
  static let strongJoints: [[String]] = phrases(
    """
    and then, then, after that, afterwards, and after that, and also, also, and finally, \
    finally, and now, plus, meanwhile, and meanwhile, in the meantime, und dann, dann, danach, \
    anschließend, und danach, außerdem, et puis, puis, ensuite, et ensuite, après ça
    """)
  /// Starts something new only when a request follows: "cats and dogs" is one wish.
  static let weakJoints: [[String]] = phrases(
    "and, und, et, or, oder, ou, next, and next")

  /// Continue what was said instead of adding to it.
  static let continuations: Set<String> = [
    "in", "on", "at", "to", "for", "from", "with", "of", "about", "by", "near", "under", "over",
    "between", "that", "which", "who", "where", "the", "a", "an", "my", "this", "these", "those",
    "one", "ones", "but", "only", "as", "like", "into", "onto", "around", "until", "not", "it",
    "im", "in", "auf", "mit", "von", "für", "aus", "bei", "zum", "zur", "der", "die", "das", "den",
    "dans", "sur", "avec", "pour", "de", "du", "des", "le", "la", "les", "qui", "à", "au", "aux",
  ]

  /// Apps whose names are also ordinary words. "Open notes from yesterday" isn't about the app.
  static let everydayNames: Set<String> = [
    "notes", "mail", "messages", "photos", "music", "calendar", "reminders", "maps", "home",
    "books",
    "news", "stocks", "weather", "clock", "contacts", "preview", "podcasts", "numbers", "pages",
    "tips", "shortcuts", "terminal", "console", "tv", "games", "chess", "dictionary", "journal",
    "passwords", "phone", "find my", "voice memos", "settings", "system settings", "notizen",
    "musik", "fotos", "karten", "kalender", "nachrichten",
  ]

  static let articles: Set<String> = [
    "the", "my", "a", "an", "die", "das", "der", "den", "mein", "meine", "le", "la", "l'", "mon",
    "ma", "app",
  ]

  private static func phrases(_ list: String) -> [[String]] {
    list.split(separator: ",")
      .map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
      .filter { !$0.isEmpty }
      .sorted { $0.count > $1.count }
  }

  /// How many words of the longest phrase `words` starts with. Zero when it starts with none.
  static func match(_ phrases: [[String]], at words: ArraySlice<Token>) -> Int {
    for phrase in phrases where words.count >= phrase.count {
      if zip(phrase, words).allSatisfy({ $0 == $1.key }) { return phrase.count }
    }
    return 0
  }
}
