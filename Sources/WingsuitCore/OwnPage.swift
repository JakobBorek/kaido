import Foundation

/// The pages of the app's own settings. It can't click its own window, so it opens them itself: "show me your voice settings", "check whether there's
/// an update for you".
public enum OwnPage: String, Sendable, Hashable, CaseIterable {
  case models, teach, coding, voice, general, usage, privacy, about, developer
  /// The page about the app, where it looks for a new version at once.
  case updates

  /// Nil when it's about something else. Only with the app's name, or "your": "open the settings" means the Mac's or those of the app in front.
  public static func asked(for text: String) -> OwnPage? {
    let words = text.lowercased().replacing("’", with: "'").split {
      !$0.isLetter && !$0.isNumber && $0 != "'"
    }.map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : String($0) }
    guard words.count <= 14 else { return nil }
    let name = words.firstIndex(where: QuitWish.isTheApp)
    // "Hey Kaido, open the settings" only calls it.
    let isCalled =
      name == 0 || name == 1 && ["hey", "hi", "ok", "okay", "so", "hallo"].contains(words[0])
    let isAbout =
      words.contains { ["your", "yourself", "you", "deine", "deinen", "dich", "dir"].contains($0) }
      || (name != nil && !isCalled) || words.dropFirst(2).contains(where: QuitWish.isTheApp)
    let sentence = " " + words.joined(separator: " ") + " "
    func has(_ some: String...) -> Bool { some.contains { sentence.contains(" \($0) ") } }
    let isUpdate = has(
      "update", "updates", "new version", "newer version", "latest version", "neue version",
      "aktualisierung")
    if isUpdate, isAbout,
      has(
        "check", "check for", "is there", "are there", "look for", "do you have", "have you", "any",
        "gibt es", "hast du", "such", "suche", "open", "show")
    {
      return .updates
    }
    guard isAbout,
      has(
        "open", "show", "go to", "bring up", "take me to", "pull up", "öffne", "zeig", "zeige",
        "geh"),
      has("settings", "setting", "page", "preferences", "einstellungen", "einstellung", "seite")
    else { return nil }
    if has("about", "über") { return .about }
    if has("voice", "microphone", "stimme", "mikrofon") { return .voice }
    if has("model", "models", "ai", "modelle") { return .models }
    if has("phone", "telegram", "coding", "handy", "telefon") { return .coding }
    if has("usage", "budget", "costs", "kosten", "verbrauch") { return .usage }
    if has("privacy", "datenschutz") { return .privacy }
    if has("developer", "entwickler") { return .developer }
    if has("teach", "memory", "memories", "skills") { return .teach }
    if has("settings", "preferences", "einstellungen") { return .general }
    return nil
  }
}
