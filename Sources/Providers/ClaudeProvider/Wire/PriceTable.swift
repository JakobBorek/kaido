import WingsuitCore

/// Published prices in dollars per million tokens, from
/// https://platform.claude.com/docs/en/about-claude/pricing on 2026-12-22.
enum PriceTable {
  /// Marks a request that ran in fast mode: `claude-opus-5-6-fast`. It costs twice as much.
  static let fastSuffix = "-fast"

  /// Never too low: a model that isn't in the table counts as the most expensive one of its family,
  /// or of all when the family is new.
  static func price(of model: String) -> ModelPrice {
    let isFast = model.hasSuffix(fastSuffix)
    let name = withoutDate(isFast ? String(model.dropLast(fastSuffix.count)) : model)
    let price = published[name] ?? estimate(for: name)
    return isFast ? price * 2 : price
  }

  /// Haiku 5.5 costs a fifth for prompts up to 100,000 tokens, which is nearly all of ours. Without this the budget ran out five
  /// times too early.
  static func share(of usage: TokenUsage, model: String) -> Double {
    withoutDate(model) == "claude-haiku-5-5" && usage.promptTokens <= 100_000 ? 0.2 : 1
  }

  static func isPublished(_ model: String) -> Bool {
    published[withoutDate(model)] != nil
  }

  private static let published: [String: ModelPrice] = [
    "claude-fable-5-2": price(8, 40, cached: 0.025),
    "claude-mythos-5-2": price(8, 40, cached: 0.025),
    "claude-fable-5-1": price(10, 50, cached: 0.025),
    "claude-mythos-5-1": price(10, 50, cached: 0.025),
    "claude-fable-5": price(10, 50),
    "claude-mythos-5": price(10, 50),
    "claude-opus-5-6": price(4, 20, cached: 0.05),
    "claude-opus-5-5": price(4, 20, cached: 0.05),
    "claude-opus-5": price(5, 25),
    "claude-opus-4-8": price(5, 25),
    "claude-opus-4-7": price(5, 25),
    "claude-opus-4-6": price(5, 25),
    "claude-opus-4-5": price(5, 25),
    "claude-opus-4-1": price(15, 75),
    "claude-opus-4": price(15, 75),
    "claude-sonnet-5-6": price(2, 10, cached: 0.05),
    "claude-sonnet-5-5": price(2, 10, cached: 0.05),
    "claude-sonnet-5": price(2, 10),
    "claude-sonnet-4-6": price(3, 15),
    "claude-sonnet-4-5": price(3, 15),
    "claude-sonnet-4": price(3, 15),
    // For prompts of more than 100,000 tokens. See `share`.
    "claude-haiku-5-5": price(0.5, 2.5),
    "claude-haiku-4-5": price(1, 5),
  ]

  /// Cache writes cost 1.25 times the input price for five minutes and twice for an hour.
  private static func price(
    _ input: Double, _ output: Double, cached: Double = 0.1
  ) -> ModelPrice {
    ModelPrice(
      input: input, output: output, cacheRead: input * cached, cacheWrite5m: input * 1.25,
      cacheWrite1h: input * 2)
  }

  private static func estimate(for name: String) -> ModelPrice {
    let family = ["opus", "sonnet", "haiku", "fable", "mythos"].first { name.contains($0) }
    let related = published.filter { family == nil || $0.key.contains(family ?? "") }
    return related.values.reduce(price(0, 0)) { $0.highest(with: $1) }
  }

  /// `claude-haiku-4-5-20251001` is `claude-haiku-4-5`.
  private static func withoutDate(_ model: String) -> String {
    guard let dash = model.lastIndex(of: "-") else { return model }
    let end = model[model.index(after: dash)...]
    return end.count == 8 && end.allSatisfy(\.isNumber) ? String(model[..<dash]) : model
  }
}

extension ModelPrice {
  fileprivate static func * (price: ModelPrice, factor: Double) -> ModelPrice {
    ModelPrice(
      input: price.input * factor, output: price.output * factor,
      cacheRead: price.cacheRead * factor, cacheWrite5m: price.cacheWrite5m * factor,
      cacheWrite1h: price.cacheWrite1h * factor)
  }

  fileprivate func highest(with other: ModelPrice) -> ModelPrice {
    ModelPrice(
      input: max(input, other.input), output: max(output, other.output),
      cacheRead: max(cacheRead, other.cacheRead),
      cacheWrite5m: max(cacheWrite5m, other.cacheWrite5m),
      cacheWrite1h: max(cacheWrite1h, other.cacheWrite1h))
  }
}
