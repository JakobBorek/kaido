import Foundation
import Observation
import WingsuitCore

/// The weekly budget as typed.
enum BudgetInput {
  static let range = 1.0...1000.0
  static let step = 5.0

  /// Reads an amount the way people write it: with or without a dollar sign, with a comma or a point,
  /// in Latin or other digits. Nil when it isn't one.
  static func parse(_ text: String) -> Double? {
    var digits = ""
    var separators: [String.Index] = []
    let amount = text.replacing("US$", with: "").replacing("USD", with: "")
    for character in amount.trimmingCharacters(in: .whitespacesAndNewlines) {
      if let value = character.wholeNumberValue, (0...9).contains(value) {
        digits.append(String(value))
      } else if ".,".contains(character) {
        separators.append(digits.endIndex)
        digits.append(".")
      } else if !"$ \u{A0}\u{202F}\u{200E}\u{200F}\u{061C}".contains(character) {
        return nil
      }
    }
    // One separator with one or two digits after it marks the cents. Anything else groups thousands.
    if let last = separators.last {
      let cents = digits.distance(from: last, to: digits.endIndex) - 1
      let whole = digits[..<last].filter { $0 != "." }
      if cents == 1 || cents == 2 {
        digits = (whole.isEmpty ? "0" : whole) + "." + digits[digits.index(after: last)...]
      } else {
        digits.removeAll { $0 == "." }
      }
    }
    return Double(digits)
  }

  static func problem(
    with text: String, smallest: Double = range.lowerBound, name: String = "weekly budget"
  ) -> String? {
    guard let amount = parse(text) else { return "Enter an amount in dollars, such as 20." }
    if amount < smallest { return "The smallest \(name) is \(money(smallest))." }
    if amount > range.upperBound { return "The largest \(name) is \(money(range.upperBound))." }
    return nil
  }

  /// Whole dollars without cents, for the budget itself.
  static func money(_ amount: Double) -> String {
    let isWhole = amount.rounded() == amount
    return amount.formatted(.currency(code: "USD").precision(.fractionLength(isWhole ? 0 : 2)))
  }

  /// What was spent. Tiny amounts mustn't look free.
  static func spent(_ amount: Double) -> String {
    if amount > 0, amount < 0.01 {
      return "< " + 0.01.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }
    return amount.formatted(.currency(code: "USD").precision(.fractionLength(2)))
  }
}

@MainActor
@Observable
final class UsageModel {
  private(set) var snapshot = UsageSnapshot()
  private(set) var weeks: [WeeklySpend] = []
  private(set) var problem: String?
  var budgetText: String
  var dailyText: String

  @ObservationIgnored private let usage: any UsageTracking
  @ObservationIgnored private let history: (@Sendable () async -> [WeeklySpend])?
  @ObservationIgnored private let settings: SettingsMirror

  init(
    settings: SettingsMirror, usage: any UsageTracking,
    history: (@Sendable () async -> [WeeklySpend])?
  ) {
    self.settings = settings
    self.usage = usage
    self.history = history
    budgetText = Self.editable(settings.values.weeklyBudgetUSD)
    dailyText = settings.values.dailyLimitUSD.map(Self.editable) ?? ""
  }

  /// Off until the user wants it. It starts with a fair share of the week.
  var hasDailyLimit: Bool {
    get { settings.values.dailyLimitUSD != nil }
    set { setDaily(newValue ? max(1, (budget / 4).rounded()) : nil) }
  }

  func commitDaily() {
    guard hasDailyLimit else { return }
    problem = BudgetInput.problem(with: dailyText, smallest: 0.5, name: "daily limit")
    guard problem == nil, let amount = BudgetInput.parse(dailyText) else { return }
    setDaily(amount)
  }

  private func setDaily(_ amount: Double?) {
    problem = nil
    settings.set(\.dailyLimitUSD, to: amount)
    dailyText = amount.map(Self.editable) ?? ""
  }

  var budget: Double { settings.values.weeklyBudgetUSD }
  var fraction: Double { budget > 0 ? snapshot.weekUSD / budget : 1 }
  var hasHistory: Bool { history != nil }

  func refresh() async {
    let latest = await usage.snapshot()
    let past = await history?() ?? []
    if snapshot != latest { snapshot = latest }
    if weeks != past { weeks = past }
  }

  /// Takes what's in the field. A wrong amount stays there with an explanation and changes nothing.
  func commitBudget() {
    problem = BudgetInput.problem(with: budgetText)
    guard problem == nil, let amount = BudgetInput.parse(budgetText) else { return }
    set(amount)
  }

  func stepBudget(by steps: Double) {
    let next = budget + steps * BudgetInput.step
    set(min(max(next, BudgetInput.range.lowerBound), BudgetInput.range.upperBound))
  }

  /// Puts the saved amount back into the field.
  func resetBudgetText() {
    budgetText = Self.editable(budget)
    problem = nil
  }

  private func set(_ amount: Double) {
    problem = nil
    settings.set(\.weeklyBudgetUSD, to: amount)
    budgetText = Self.editable(amount)
  }

  private static func editable(_ amount: Double) -> String { BudgetInput.money(amount) }
}
