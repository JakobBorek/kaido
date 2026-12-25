import Foundation

/// "Hey Kaido", said to a Mac that isn't listening to anything else.
public enum WakePhrase {
  private static let greetings: Set<String> = [
    "hey", "hei", "hay", "hej", "ey", "hi", "hello", "hallo", "ok", "okay",
  ]
  /// "Hey Kate" and "hey kite" are somebody or something else, so they count only once the bar is open.
  private static let names = AppIdentity.spokenNames.union(AppIdentity.heardAs).union([
    "cairo", "kyoto",
  ])

  /// Whether what somebody just began to say calls the app. A little word may come first: "so, hey Kaido".
  public static func opens(_ text: String) -> Bool {
    let words = text.lowercased().split { !$0.isLetter }.map(String.init)
    for start in 0..<min(3, words.count) where greetings.contains(words[start]) {
      let next = words.dropFirst(start + 1).prefix(2)
      if let first = next.first, names.contains(first) || names.contains(next.joined()) {
        return true
      }
    }
    return false
  }
}
