import Foundation

/// "Quit Kaido", "Kaido, turn yourself off": the app itself should go. Nothing annoys more than something that stays when it's told to leave, so this comes
/// ahead of everything else, and it's never discussed.
public enum QuitWish {
  public static let verbs = [
    "quit", "close", "exit", "shut down", "turn off", "switch off", "kill", "terminate", "end",
    "beende", "schließ", "schließe",
  ]

  /// `isApp` says whether another app on this Mac has that name. "Quit Keto" is about that one, if there is one.
  public static func isMeant(by text: String, isApp: (String) -> Bool = { _ in false }) -> Bool {
    let (words, isCalled) = plain(text)
    guard !words.isEmpty, words.count <= 7 else { return false }
    let sentence = words.joined(separator: " ")
    if phrases.contains(sentence) { return true }
    if isCalled, alone.contains(sentence) || onlyHeardAsQuit.contains(sentence) { return true }
    let object =
      (verbs + heardAsQuit).first { sentence.hasPrefix($0 + " ") }
      .map { sentence.dropFirst($0.count + 1) }
      ?? around.first { sentence.hasPrefix($0.0 + " ") && sentence.hasSuffix(" " + $0.1) }
      .map { sentence.dropFirst($0.0.count + 1).dropLast($0.1.count + 1) }
    guard let object else { return false }
    let name = object.split(separator: " ").filter { !fillers.contains(String($0)) }.joined()
    let isAfterQuit = words[0] == "quit" || heardAsQuit.contains(words[0])
    return isTheApp(name) || sounds(name, isAfterQuit: isAfterQuit) && !isApp(name)
  }

  /// "Quit", "close Ka": whoever thinks ahead waits for the rest.
  public static func mayBegin(_ text: String) -> Bool {
    let sentence = plain(text).words.joined(separator: " ")
    let verb = (verbs + heardAsQuit).first { sentence == $0 || sentence.hasPrefix($0 + " ") }
    guard let verb else { return false }
    let start = sentence.dropFirst(verb.count).filter { $0 != " " }
    guard let first = start.first else { return true }
    return start.count < 6 && "kcgqi".contains(first) && !isTheApp(start)
      && !sounds(start, isAfterQuit: true)
  }

  /// One of its names, as somebody writes it or as the recognizer has heard it before.
  public static func isTheApp(_ name: String) -> Bool {
    names.contains(name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
  }

  /// "Quit Kaido" ends in K and begins with it again, and the recognizer writes "quick Kato", "quick Ido" or "quit KDO" as often as what was said.
  private static let heardAsQuit =
    ["quick", "quite", "quits", "quitte", "kwit"] + onlyHeardAsQuit
  /// No words of their own, so they're enough after the name. "Kaido, quick!" isn't.
  private static let onlyHeardAsQuit = ["queet", "queed", "quid", "quitt", "quet"]

  /// "Guido", "kai dough", "keto": the name isn't a word, so what's closest is written. After "quit" it can't be anything else, unless there's an app with that
  /// name.
  private static func sounds(_ name: String, isAfterQuit: Bool) -> Bool {
    if AppIdentity.heardAfterHey.contains(name) { return true }
    if isAfterQuit, ["idon't", "kdo", "kto", "cdo"].contains(name) { return true }
    let whole = isAfterQuit && name.first.map("aeiy".contains) == true ? "k" + name : name
    return whole.wholeMatch(
      of:
        /(k|c|g|q|kh|ch)(a|ae|ai|ay|aye|e|ei|ey|i|ie|y|ye|ya|ia|ui|uy|ua)[hwj]?(d|dd|t|tt|th|dt)e?(o|oh|oe|ow|ou|oo|u|ough|eau|os)/
    ) != nil
  }

  private static let names = AppIdentity.spokenNames.union(AppIdentity.heardAs)
    .union(["cairo", "kyoto"])
  private static let fillers: Set = [
    "the", "app", "application", "program", "my", "please", "die", "das", "programm", "bitte",
    "mal", "jetzt",
  ]

  /// A sentence without politeness around it, and whether the app was called by its name.
  private static func plain(_ text: String) -> (words: [String], isCalled: Bool) {
    var words = text.lowercased().replacing("’", with: "'").split {
      !$0.isLetter && !$0.isNumber && $0 != "'"
    }.map(String.init)
    var isCalled = false
    var isShorter = true
    while isShorter {
      isShorter = false
      for start in openings where words.count > start.count && words.starts(with: start) {
        words.removeFirst(start.count)
        isShorter = true
      }
      if let first = words.first, words.count > 1, isTheApp(first) {
        words.removeFirst()
        (isCalled, isShorter) = (true, true)
      }
      for end in endings where words.count > end.count && words.suffix(end.count).elementsEqual(end)
      {
        words.removeLast(end.count)
        isShorter = true
      }
    }
    return (words, isCalled)
  }

  /// The longest first, or "right now" would lose its "now".
  private static func split(_ phrases: [String]) -> [[String]] {
    phrases.map { $0.split(separator: " ").map(String.init) }.sorted { $0.count > $1.count }
  }
  private static let openings = split([
    "hey", "hi", "hello", "ok", "okay", "so", "um", "uh", "well", "yes", "no", "yeah", "just",
    "now", "please", "and", "then", "can you", "could you", "would you", "will you",
    "i want you to", "i'd like you to", "you should", "you can", "go ahead and", "bitte",
    "kannst du", "jetzt", "also", "und", "ja", "nein",
  ])
  private static let endings = split([
    "please", "now", "right now", "right away", "immediately", "completely", "again", "already",
    "for today", "thanks", "thank you", "for me", "bitte", "jetzt", "sofort", "danke", "komplett",
    "wieder", "mal",
  ])
  private static let phrases: Set = [
    "quit yourself", "close yourself", "shut yourself down", "shut down yourself",
    "turn yourself off", "switch yourself off", "turn off yourself", "exit yourself",
    "end yourself", "terminate yourself", "kill yourself", "stop operating my mac",
    "stop controlling my mac", "stop operating my computer", "stop controlling my computer",
    "beende dich", "beende dich selbst", "schließ dich", "schließe dich", "schalte dich aus",
    "schalt dich aus", "mach dich aus",
  ]
  /// Only after its name. "Quit" by itself is about whatever is in front.
  private static let alone: Set = [
    "quit", "exit", "terminate", "turn off", "switch off", "beenden", "schließen", "ausschalten",
    "ausmachen", "zumachen",
  ]
  private static let around = [
    ("turn", "off"), ("switch", "off"), ("shut", "down"), ("close", "down"), ("mach", "aus"),
    ("mach", "zu"), ("mache", "aus"), ("mache", "zu"), ("schalte", "aus"), ("schalt", "aus"),
    ("schalte", "ab"), ("schalt", "ab"),
  ]
}
