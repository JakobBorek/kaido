import Foundation

/// "Kaido, mute", "stop listening": the microphone goes off, and whatever is under way goes on. "Mute" without the app's name is about the sound of
/// the Mac.
public enum MuteWish {
  public static func isMeant(by text: String) -> Bool {
    let (words, isNamed) = plain(text)
    return always.contains(words) || isNamed && called.contains(words)
  }

  private static let called: Set = [
    "mute", "go mute", "go on mute", "go to mute", "mute it", "stumm", "stummschalten", "sei stumm",
    "geh auf stumm",
  ]
  private static let always: Set = [
    "stop listening", "stop listening to me", "stop listening to us", "stop listening to this",
    "don't listen", "don't listen to me", "don't listen to us", "don't listen to this",
    "mute yourself", "mute the microphone", "mute the mic", "mute your microphone",
    "mute your mic", "mute my microphone", "mute my mic", "turn off the microphone",
    "turn off the mic", "turn the microphone off", "turn the mic off", "turn off your microphone",
    "turn your microphone off", "turn off your mic", "switch off the microphone", "microphone off",
    "mic off", "hör auf zuzuhören", "hör nicht zu", "hör nicht mehr zu", "hör weg", "mikro aus",
    "mikrofon aus", "mach das mikro aus", "mach das mikrofon aus", "mach dein mikro aus",
    "mach dein mikrofon aus", "schalte das mikrofon aus", "schalt das mikrofon aus",
    "schalte das mikro aus", "schalt das mikro aus", "schalte dich stumm", "schalt dich stumm",
    "stell dich stumm",
  ]
  private static let around: Set = [
    "hey", "hi", "ok", "okay", "please", "can", "you", "could", "now", "just", "for", "a", "moment",
    "minute", "second", "sec", "bit", "while", "um", "uh", "quickly", "bitte", "jetzt", "mal",
    "kurz",
    "so", "and",
  ]

  private static func plain(_ text: String) -> (String, isNamed: Bool) {
    var words = text.lowercased().replacing("’", with: "'").split {
      !$0.isLetter && !$0.isNumber && $0 != "'"
    }.map(String.init)
    var isNamed = false
    // "Kaido, please mute" has been written down as "kind of please mute".
    if let index = words.firstIndex(of: "kind"), index < 2, words.dropFirst(index + 1).first == "of"
    {
      words.replaceSubrange(index...(index + 1), with: [AppIdentity.name.lowercased()])
    }
    func isAround(_ word: String) -> Bool {
      if QuitWish.isTheApp(word) {
        isNamed = true
        return true
      }
      return around.contains(word)
    }
    while words.count > 1, let first = words.first, isAround(first) { words.removeFirst() }
    while words.count > 1, let last = words.last, isAround(last) { words.removeLast() }
    return (words.joined(separator: " "), isNamed)
  }
}
