import Foundation

/// A company whose models can be used with the user's own key, over the interface nearly all of them share.
public struct ModelService: Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  public var baseURL: URL
  public var keyPage: URL
  public var pricePage: URL
  /// What's special about the key, for the list.
  public var offer: String?
  /// What somebody should know before they use it.
  public var note: String?

  private init(
    _ id: String, _ name: String, _ base: String, _ keys: String, _ prices: String,
    offer: String? = nil, note: String? = nil
  ) {
    self.id = id
    self.name = name
    (self.offer, self.note) = (offer, note)
    baseURL = URL(string: base)!
    keyPage = URL(string: keys)!
    pricePage = URL(string: prices)!
  }

  public static let all = [
    ModelService(
      "openai", "OpenAI", "https://api.openai.com/v1", "https://platform.openai.com/api-keys",
      "https://openai.com/api/pricing/"),
    ModelService(
      "google", "Google", "https://generativelanguage.googleapis.com/v1beta/openai",
      "https://aistudio.google.com/apikey", "https://ai.google.dev/gemini-api/docs/pricing",
      offer:
        "Gemini. The key comes with your Google account, and quick models are free up to a limit",
      note:
        "Without billing, Google’s quick models cost nothing up to a daily limit, and Google may use what’s sent to improve its products. Google doesn’t let other apps sign in with a Gemini plan."
    ),
    ModelService(
      "openrouter", "OpenRouter", "https://openrouter.ai/api/v1",
      "https://openrouter.ai/settings/keys", "https://openrouter.ai/models"),
    ModelService(
      "x-ai", "xAI", "https://api.x.ai/v1", "https://console.x.ai",
      "https://docs.x.ai/docs/models"),
    ModelService(
      "mistralai", "Mistral", "https://api.mistral.ai/v1",
      "https://console.mistral.ai/api-keys", "https://mistral.ai/pricing"),
    ModelService(
      "groq", "Groq", "https://api.groq.com/openai/v1", "https://console.groq.com/keys",
      "https://groq.com/pricing"),
  ]

  /// Programs that run models on this Mac, where they answer unless the user has changed it.
  public static let onThisMac: [(name: String, address: String)] = [
    ("LM Studio", "http://localhost:1234/v1"), ("Ollama", "http://localhost:11434/v1"),
  ]

  public static func at(_ url: URL) -> ModelService? {
    all.first { $0.baseURL.host() == url.host()?.lowercased() }
  }

  /// Dollars per million tokens (new, written, read again) as published on 24 December 2026. A suggestion the
  /// user can change: companies change their prices, and most don't say them over the interface.
  private static let prices: [String: (Double, Double, Double)] = [
    "gpt-6.3-astra": (8, 40, 0.4), "gpt-6.2-astra": (8, 40, 0.4), "gpt-6-astra": (10, 50, 1),
    "gpt-6.2-sol": (2, 10, 0.1), "gpt-6.1-sol": (2, 10, 0.1), "gpt-6-sol": (2, 10, 0.2),
    "gpt-6.1-terra": (1, 5, 0.05), "gpt-6-luna": (0.1, 0.5, 0.01),
    "gemini-helium": (1.5, 7.5, 0.075), "gemini-4-neon": (3, 15, 0.15),
    "gemini-4-hydrogen": (1.5, 7.5, 0.075), "gemini-4-carbon": (4, 20, 0.2),
    "gemini-4-argon": (4, 20, 0.2), "gemini-3.8-flash": (0.825, 4.125, 0.0825),
    "gemini-3.7-flash": (0.75, 3.75, 0.075), "gemini-3.6-flash": (0.75, 3.75, 0.075),
    "grok-4.7": (2, 6, 0.5), "grok-4.6": (2, 6, 0.5), "grok-4.5": (2, 6, 0.3),
    "mistral-5-nano": (0.042, 0.12, 0.005), "mistral-5-flash": (0.084, 0.24, 0.01),
    "mistral-large-4-0": (0.7, 2.1, 0.07), "mistral-medium-3-5": (1.5, 7.5, 1.5),
  ]

  public static func suggestedPrice(of model: String) -> ModelPrice? {
    let name = model.split(separator: "/").last.map(String.init) ?? model
    return prices[name].map { ModelPrice(input: $0.0, output: $0.1, cached: $0.2) }
  }
}

extension ModelPrice {
  /// For services that charge nothing extra for remembering.
  public init(input: Double, output: Double, cached: Double? = nil) {
    self.init(
      input: input, output: output, cacheRead: cached ?? input, cacheWrite5m: input,
      cacheWrite1h: input)
  }
}

/// A model as its service lists it. What the service doesn't say is nil.
public struct OfferedModel: Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String?
  public var price: ModelPrice?
  public var contextTokens: Int?
  /// Sees pictures and uses tools: without both it can't operate a Mac.
  public var isCapable: Bool?

  public init(
    id: String, name: String? = nil, price: ModelPrice? = nil, contextTokens: Int? = nil,
    isCapable: Bool? = nil
  ) {
    self.id = id
    self.name = name
    self.price = price
    self.contextTokens = contextTokens
    self.isCapable = isCapable
  }
}

/// The keys of other services, each together with the host it's for. Whatever the settings say later, a key is never sent to anyone
/// else. All of them are one item in the Keychain, so macOS asks for it only once.
public enum BoundKey {
  public static func pack(_ key: String, for url: URL) -> String {
    "\(url.host()?.lowercased() ?? "") \(key)"
  }

  /// `stored` with the key for this service added or changed. Nil takes it out, and nothing is left when it was the only one.
  public static func setting(_ key: String?, for url: URL, in stored: String?) -> String? {
    let host = url.host()?.lowercased() ?? ""
    var lines = (stored ?? "").split(separator: "\n").map(String.init)
      .filter { $0.contains(" ") && !$0.hasPrefix(host + " ") }
    if let key { lines.append(pack(key, for: url)) }
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
  }

  public static func key(in stored: String?, for url: URL) -> String? {
    guard let stored, let host = url.host()?.lowercased() else { return nil }
    // Saved before there were other services: only for a server on this Mac.
    guard stored.contains(" ") else { return CustomEndpoint.isLoopback(url) ? stored : nil }
    for line in stored.split(separator: "\n") {
      let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
      if parts.count == 2, parts[0] == host, !parts[1].isEmpty { return String(parts[1]) }
    }
    return nil
  }
}
