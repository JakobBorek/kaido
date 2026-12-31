import Foundation

/// "Goodbye, Kaido": it has done what it was there for, and goes out of sight. Only with its name, or everybody who hangs up the phone would send it away.
public enum Farewell {
  static let phrases = [
    "goodbye", "good bye", "bye", "bye bye", "see you", "see you later", "ciao", "tschüss",
    "tschüß", "auf wiedersehen", "bis später",
  ]

  public static func isMeant(by text: String) -> Bool {
    var words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    while let first = words.first,
      ["ok", "okay", "alright", "thanks", "thank", "you", "danke"]
        .contains(first), words.count > 2
    { words.removeFirst() }
    guard words.count > 1 else { return false }
    let (start, end) = (
      words.dropLast().joined(separator: " "), words.dropFirst().joined(separator: " ")
    )
    return phrases.contains(start) && isTheApp(words[words.count - 1])
      || phrases.contains(end) && isTheApp(words[0])
  }

  /// "Kyoto" and "Cairo" right behind a goodbye are the app, too.
  static func isTheApp(_ word: String) -> Bool {
    QuitWish.isTheApp(word) || AppIdentity.heardAfterHey.contains(word)
  }
}
