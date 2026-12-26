import Foundation

/// Whether somebody speaks German. Then the few sentences the app says without a model are German, too. Everything else is said by the model, in whatever
/// language it was asked.
public enum Tongue {
  /// Set while something is done for somebody who has asked in German.
  @TaskLocal public static var speaksGerman = false

  /// One of the two, for whoever is listening right now.
  public static func said(_ english: String, _ german: String) -> String {
    speaksGerman ? german : english
  }

  private static let german: Set = [
    "der", "das", "den", "dem", "ein", "eine", "einen", "einem", "einer", "mein", "meine", "meinen",
    "meinem", "dein", "deine", "ich", "du", "mir", "mich", "dir", "dich", "uns", "ist", "sind",
    "bist", "und", "oder", "nicht", "bitte", "auf", "aus", "zum", "zur", "für", "mit", "von", "vom",
    "nach", "bei", "wie", "wo", "wann", "warum", "wer", "mach", "mache", "bau", "baue", "öffne",
    "schließ", "schließe", "zeig", "zeige", "spiel", "spiele", "stell", "stelle", "geh", "gehe",
    "such", "suche", "schreib", "schreibe", "schick", "schicke", "lauter", "leiser", "heller",
    "dunkler", "schreibtisch", "fenster", "ordner", "datei", "einstellungen", "weit", "schon",
    "fertig", "programmier", "programmiere", "nächster", "nächstes", "nächsten", "lied", "ton",
    "schalt", "schalte", "sperr", "sperre", "halt", "wach", "nochmal", "wieder", "jetzt", "über",
    "helligkeit", "lautstärke", "dunkelmodus", "webseite", "alles", "alle", "google", "links",
    "rechts", "weiter", "weitermachen", "soll", "machen", "macht", "läuft",
  ]
  private static let english: Set = [
    "the", "a", "an", "is", "are", "my", "me", "to", "of", "for", "on", "off", "turn", "play",
    "open",
    "go", "and", "please", "what", "how", "it", "with", "in", "this", "that", "show", "put", "make",
    "set", "you", "i", "at", "from", "by", "search", "find", "up", "down", "next", "left", "right",
    "song", "music", "volume", "screen", "window", "stop", "back",
  ]

  public static func isGerman(_ text: String) -> Bool {
    let words = text.lowercased().split { !$0.isLetter }.map(String.init)
    let (mine, theirs) = (words.count(where: german.contains), words.count(where: english.contains))
    return mine > theirs || mine > 0 && text.contains { "äöüß".contains($0.lowercased()) }
  }
}
