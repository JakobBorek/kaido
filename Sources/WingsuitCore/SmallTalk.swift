import Foundation

/// The short things people write in a chat: thanks, hello, yes, no. None of them is an order.
public enum SmallTalk {
  /// Letters and digits only. An emoji that says something stays.
  private static func words(_ text: String) -> [String] {
    text.lowercased().replacing("’", with: "'").split {
      !$0.isLetter && !$0.isNumber && $0 != "'" && !"👍👎🙏❤🔥🎉😊😍".contains($0)
    }.map(String.init)
  }

  private static let thanks: Set = [
    "thanks", "thank", "you", "thx", "ty", "ok", "okay", "cool", "nice", "great", "good", "job",
    "work", "perfect", "awesome", "amazing", "super", "wow", "love", "it", "very", "so", "much",
    "looks", "well", "done", "lol", "haha", "danke", "dir", "schön", "sehr", "gut", "toll",
    "klasse", "perfekt", "passt", "geil", "krass", "stark", "gemacht", "sieht", "aus", "👍", "🙏",
    "❤", "🔥", "🎉", "😊", "😍", "alright", "alles", "klar", "that's", "das", "ist", "is", "this",
    "really", "echt",
  ]
  /// At least one of these has to be there: "it is so good" is praise, "it is you" isn't anything.
  private static let praise: Set = [
    "thanks", "thank", "thx", "ty", "ok", "okay", "cool", "nice", "great", "good", "perfect",
    "awesome", "amazing", "super", "wow", "love", "lol", "haha", "danke", "schön", "gut", "toll",
    "klasse", "perfekt", "passt", "geil", "krass", "stark", "alright", "klar", "👍", "🙏", "❤", "🔥",
    "🎉", "😊", "😍",
  ]

  public static func isThanks(_ text: String) -> Bool {
    let words = words(text)
    return !words.isEmpty && words.count <= 7 && words.allSatisfy(thanks.contains)
      && words.contains(where: praise.contains)
  }

  public static func isGreeting(_ text: String) -> Bool {
    let words = words(text)
    let greetings: Set = [
      "hi", "hello", "hey", "hallo", "moin", "servus", "yo", "guten", "morgen", "tag", "abend",
      "morning", "evening", "there", "kaido", "are", "you", "bist", "du", "da",
    ]
    return !words.isEmpty && words.count <= 5 && words.allSatisfy(greetings.contains)
      && words != ["kaido"] || words == ["kaido"]
  }

  /// Nil when it's more than a yes or a no.
  public static func isYes(_ text: String) -> Bool? {
    let said = words(text).filter { !["please", "bitte", "it", "das", "es"].contains($0) }
      .joined(separator: " ")
    let yes: Set = [
      "yes", "y", "yep", "yeah", "yup", "sure", "ok", "okay", "go ahead", "do", "allow", "approve",
      "approved", "fine", "ja", "jo", "jap", "klar", "mach", "ja mach", "yes do", "erlauben",
      "erlaubt", "in ordnung", "passt", "👍", "yes allow", "sure go ahead", "yes go ahead",
    ]
    let no: Set = [
      "no", "n", "nope", "nah", "don't", "do not", "don't do", "no don't", "stop", "cancel",
      "never", "deny",
      "nein", "nee", "nicht", "lass", "auf keinen fall", "abbrechen", "ablehnen", "👎", "no thanks",
      "nein danke",
    ]
    return yes.contains(said) ? true : no.contains(said) ? false : nil
  }
}
