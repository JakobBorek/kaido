import WingsuitCore

/// Addresses nobody would guess, of what people ask for a lot. They only go along when it's about that.
enum KnownPages {
  static func line(for request: String) -> String? {
    let words = Set(Wording.normalized(request).split(separator: " ").map(String.init))
    let asks: Set = [
      "usage", "limit", "limits", "quota", "allowance", "verbrauch", "nutzung", "kontingent",
    ]
    guard !words.isDisjoint(with: asks) else { return nil }
    return
      "where their limits are shown: Claude at https://claude.ai/settings/usage, ChatGPT and Codex at https://chatgpt.com/codex/settings/usage. “My plan” without a name is the one whose app is in front or open: take that, never ask which"
  }
}
