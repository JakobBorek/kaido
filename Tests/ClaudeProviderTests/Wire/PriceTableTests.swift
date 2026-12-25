import Testing
import WingsuitCore

@testable import ClaudeProvider

@Suite("Prices")
struct PriceTableTests {
  private func isClose(_ price: ModelPrice, _ expected: [Double]) -> Bool {
    let values = [
      price.input, price.cacheWrite5m, price.cacheWrite1h, price.cacheRead, price.output,
    ]
    return zip(values, expected).allSatisfy { abs($0 - $1) < 1e-9 }
  }

  /// Input, 5-minute write, 1-hour write, cache read, output: the columns of the pricing page.
  @Test("every row of the published table")
  func published() {
    let rows: [(String, [Double])] = [
      ("claude-fable-5-2", [8, 10, 16, 0.20, 40]), ("claude-mythos-5-2", [8, 10, 16, 0.20, 40]),
      ("claude-fable-5-1", [10, 12.5, 20, 0.25, 50]), ("claude-fable-5", [10, 12.5, 20, 1, 50]),
      ("claude-mythos-5-1", [10, 12.5, 20, 0.25, 50]), ("claude-mythos-5", [10, 12.5, 20, 1, 50]),
      ("claude-opus-5-6", [4, 5, 8, 0.20, 20]), ("claude-opus-5-5", [4, 5, 8, 0.20, 20]),
      ("claude-opus-5", [5, 6.25, 10, 0.50, 25]), ("claude-opus-4-8", [5, 6.25, 10, 0.50, 25]),
      ("claude-opus-4-7", [5, 6.25, 10, 0.50, 25]), ("claude-opus-4-6", [5, 6.25, 10, 0.50, 25]),
      ("claude-opus-4-5-20251101", [5, 6.25, 10, 0.50, 25]),
      ("claude-opus-4-1-20250805", [15, 18.75, 30, 1.50, 75]),
      ("claude-opus-4-20250514", [15, 18.75, 30, 1.50, 75]),
      ("claude-sonnet-5-6", [2, 2.5, 4, 0.10, 10]), ("claude-sonnet-5-5", [2, 2.5, 4, 0.10, 10]),
      ("claude-sonnet-5", [2, 2.5, 4, 0.20, 10]), ("claude-sonnet-4-6", [3, 3.75, 6, 0.30, 15]),
      ("claude-sonnet-4-5-20250929", [3, 3.75, 6, 0.30, 15]),
      ("claude-sonnet-4-20250514", [3, 3.75, 6, 0.30, 15]),
      ("claude-haiku-5-5", [0.5, 0.625, 1, 0.05, 2.5]),
      ("claude-haiku-4-5-20251001", [1, 1.25, 2, 0.10, 5]),
    ]
    for (model, expected) in rows {
      #expect(isClose(PriceTable.price(of: model), expected), "\(model)")
      #expect(PriceTable.isPublished(model))
    }
  }

  @Test("fast mode costs twice as much, cache included")
  func fast() {
    #expect(isClose(PriceTable.price(of: "claude-opus-5-6-fast"), [8, 10, 16, 0.40, 40]))
    #expect(isClose(PriceTable.price(of: "claude-fable-5-2-fast"), [16, 20, 32, 0.40, 80]))
    #expect(isClose(PriceTable.price(of: "claude-opus-5-fast"), [10, 12.5, 20, 1, 50]))
  }

  @Test("an unknown model is never cheap")
  func unknown() {
    #expect(isClose(PriceTable.price(of: "claude-opus-7"), [15, 18.75, 30, 1.50, 75]))
    #expect(isClose(PriceTable.price(of: "claude-sonnet-6"), [3, 3.75, 6, 0.30, 15]))
    #expect(isClose(PriceTable.price(of: "claude-haiku-6-20270101"), [1, 1.25, 2, 0.10, 5]))
    for model in ["claude-saga-1", "", "-", "-fast", "gpt", "claude-"] {
      #expect(
        isClose(
          PriceTable.price(of: model),
          [15, 18.75, 30, 1.50, 75].map {
            model.hasSuffix("-fast") ? $0 * 2 : $0
          }), "\(model)")
    }
    #expect(!PriceTable.isPublished("claude-opus-7"))
  }

  /// The worked example on the pricing page, without the session fee.
  @Test("matches the worked example")
  func example() {
    let usage = TokenUsage(input: 10_000, output: 15_000, cacheRead: 40_000)
    #expect(abs(PriceTable.price(of: "claude-opus-5-6").cost(of: usage) - 0.348) < 1e-9)
  }

  @Test func shortPromptsCostAFifthWithHaiku() {
    let short = TokenUsage(input: 1000, output: 100, cacheRead: 14_000)
    let long = TokenUsage(input: 1000, output: 100, cacheRead: 140_000)
    #expect(PriceTable.share(of: short, model: "claude-haiku-5-5") == 0.2)
    #expect(PriceTable.share(of: long, model: "claude-haiku-5-5") == 1)
    #expect(PriceTable.share(of: short, model: "claude-opus-5-6") == 1)
  }
}
