import Foundation

/// Names that nearly every user of this app says and no recognizer knows. "How much usage is left in my plan?" was heard as "clan" once, and the
/// app opened a website with games. Only where the words around it leave no doubt.
public enum Mishearing {
  public static func corrected(_ text: String) -> String {
    var words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    let plain = words.map(Self.plain)
    let all = Set(plain)
    let isAboutUsage =
      !all.isDisjoint(with: usage) || all.contains("much") && all.contains("left")
      || all.contains("viel") && all.contains("übrig")
    for index in words.indices {
      let next = plain.indices.contains(index + 1) ? plain[index + 1] : ""
      if claude.contains(plain[index]), products.contains(next) {
        words[index] = replaced(words[index], plain[index], by: "Claude")
      } else if isAboutUsage, plans.contains(plain[index]), index > 0,
        owners.contains(plain[index - 1]) || claude.contains(plain[index - 1])
      {
        words[index] = replaced(words[index], plain[index], by: "plan")
        if claude.contains(plain[index - 1]) {
          words[index - 1] = replaced(words[index - 1], plain[index - 1], by: "Claude")
        }
      }
    }
    var result = words.joined(separator: " ")
    result = result.replacing(claudePlan) { "Claude-Plan\($0.1)" }
    result = result.replacing(chatGPT, with: "ChatGPT")
    if !all.isDisjoint(with: usage.union(["claude", "chatgpt", "openai", "plan", "agent"])) {
      result = result.replacing(codex, with: "Codex")
    }
    return result
  }

  private static func plain(_ word: String) -> String {
    word.lowercased().trimmingCharacters(in: .punctuationCharacters)
  }

  /// With the comma or question mark behind it.
  private static func replaced(_ word: String, _ plain: String, by name: String) -> String {
    word.replacingOccurrences(of: plain, with: name, options: .caseInsensitive)
  }

  private static let usage: Set = [
    "usage", "limit", "limits", "quota", "subscription", "allowance", "tokens", "credits",
    "verbrauch", "kontingent", "nutzung", "abo",
  ]
  private static let owners: Set = [
    "my", "the", "your", "our", "this", "mein", "meinem", "meinen", "meines", "dem", "im", "vom",
    "pro", "max", "chatgpt", "gpt", "claude",
  ]
  private static let plans: Set = ["clan", "klan", "plant", "plane", "clam", "planned"]
  private static let claude: Set = [
    "cloud", "clod", "claud", "klaud", "klaut", "klod", "clawed", "clot", "klot", "kloth", "glaud",
    "claudes",
  ]
  private static let products: Set = [
    "plan", "code", "usage", "limit", "limits", "app", "window", "chat", "session", "abo",
    "desktop", "opus", "sonnet", "haiku", "fable", "max", "pro", "fenster",
  ]
  private nonisolated(unsafe) static let claudePlan =
    #/(?i)\b(?:klot|kloth|klaud|claud|cloud|clod|klod|klaut)[- ]?plan(s?)\b/#
  private nonisolated(unsafe) static let chatGPT =
    #/(?i)\b(?:chat|chad|jet|chap|tschat|check)[ -]?(?:g ?p ?t|gbt|gpd|gdp|dpt|jpt|tpt|gp3)\b/#
  private nonisolated(unsafe) static let codex = #/(?i)\b(?:codecs|kodex|co dex|code x|kodecs)\b/#
}
