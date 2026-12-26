import Foundation

/// "Click send", "hit enter": what has just been written goes off, with the Return key and at once. Looking for the button takes longer, and many chats have
/// none with a name.
public enum SendWish {
  /// That and nothing else.
  public static func isMeant(by text: String) -> Bool { rest(after: text) == "" }

  /// What's still to be done after it: "click send and open Safari" returns "open Safari". Nil when it isn't about sending.
  public static func rest(after text: String) -> String? {
    let tokens = Dictation.Token.split(text)
    var index = 0
    var found = false
    while index < tokens.count {
      while index < tokens.count, tokens[index].isName || courtesies.contains(tokens[index].plain) {
        index += 1
      }
      guard let length = Dictation.longest(clear + short, at: index, in: tokens) else { break }
      let next = index + length
      guard
        next == tokens.count || tokens[next - 1].isFollowedByMark
          || courtesies.contains(tokens[next].plain)
      else { return nil }
      // People say it twice when nothing seems to happen.
      (found, index) = (true, next)
    }
    guard found else { return nil }
    return index < tokens.count ? String(text[tokens[index].range.lowerBound...]) : ""
  }

  /// Which keys send in this app. Nil where Return only begins a new line, so the button has to be found.
  public static func chord(in app: String?) -> String? {
    guard let app else { return "Return" }
    return withoutSending.contains(app) ? nil : mail[app] ?? "Return"
  }

  /// Said so clearly that it also counts at the end of a dictated text. "Please send it" may belong to the text.
  static let sending =
    ["click", "click on", "press", "hit", "tap", "tap on", "push", "quick"]
    .flatMap { verb in
      // What the recognizer makes of "send".
      ["send", "the send button", "send button", "sent", "sand", "sends", "cent", "scent"]
        .map { "\(verb) \($0)" }
    }
    + ["klick", "klicke", "klick auf", "klicke auf", "drück", "drücke", "drück auf", "drücke auf"]
    .flatMap { verb in ["senden", "absenden", "send"].map { "\(verb) \($0)" } }
  static let entering =
    ["press", "hit", "click", "tap", "push", "click on"].flatMap { verb in
      [
        "enter", "the enter key", "the enter button", "enter button", "return", "the return key",
      ].map { "\(verb) \($0)" }
    }
    + ["drück", "drücke"].flatMap { verb in
      ["enter", "die enter taste", "die eingabetaste", "return"].map { "\(verb) \($0)" }
    }
  static let clear = sending + entering
  private static let short = [
    "send", "send it", "send that", "send this", "send it now", "send now", "send the message",
    "send this message", "send the text", "send it off", "senden", "absenden", "abschicken",
    "schick es ab", "schick ab", "schick das ab", "sende es", "sende es ab", "nachricht senden",
  ]
  private static let courtesies: Set = [
    "hey", "hi", "ok", "okay", "so", "um", "uh", "please", "now", "just", "and", "then", "yes",
    "yeah", "alright", "great", "cool", "good", "perfect", "thanks", "und", "dann", "bitte",
    "jetzt", "ja", "gut", "also",
  ]

  private static let mail = [
    "com.apple.mail": "shift+super+d", "com.microsoft.Outlook": "super+Return",
    "org.mozilla.thunderbird": "super+Return", "it.bloop.airmail2": "super+Return",
  ]
  private static let withoutSending: Set = [
    "com.apple.TextEdit", "com.apple.Notes", "com.apple.iWork.Pages", "com.apple.iWork.Keynote",
    "com.apple.iWork.Numbers", "com.apple.Stickies", "com.microsoft.Word", "com.microsoft.Excel",
    "com.microsoft.Powerpoint", "com.apple.dt.Xcode", "com.apple.finder", "md.obsidian",
    "notion.id", "net.shinyfrog.bear",
  ]
}
