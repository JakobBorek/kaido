import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct UsageTests {
  @Test(arguments: [
    ("20", 20.0), ("$20", 20), (" 12.50 ", 12.5), ("12,5", 12.5), ("1,000", 1000), ("1.000", 1000),
    ("1.000,50", 1000.5), ("1,000.50", 1000.5), ("२०", 20), ("१२.५", 12.5), ("20 US$", 20),
    ("US$ 20", 20), (".5", 0.5), ("\u{200F}30\u{200F}", 30),
  ])
  func readsAmountsHoweverTheyAreWritten(_ text: String, _ amount: Double) {
    #expect(BudgetInput.parse(text) == amount)
  }

  @Test(arguments: ["", "abc", "-5", "20€", "1e3", "∞", "$"])
  func refusesEverythingElse(_ text: String) {
    #expect(BudgetInput.parse(text) == nil)
    #expect(BudgetInput.problem(with: text) != nil)
  }

  private func model(_ store: InMemorySettingsStore) -> UsageModel {
    UsageModel(settings: SettingsMirror(store), usage: MockUsageTracker(), history: nil)
  }

  @Test func changesTheBudgetAndNothingElse() {
    let store = InMemorySettingsStore()
    let model = model(store)
    var expected = store.current
    model.budgetText = "35"
    model.commitBudget()
    expected.weeklyBudgetUSD = 35
    #expect(store.current == expected)
    model.stepBudget(by: 1)
    #expect(store.current.weeklyBudgetUSD == 40)
    #expect(BudgetInput.parse(model.budgetText) == 40)
  }

  @Test func keepsTheOldBudgetWhenTheNewOneIsWrong() {
    let store = InMemorySettingsStore()
    let model = model(store)
    for text in ["zero", "0", "5000"] {
      model.budgetText = text
      model.commitBudget()
      #expect(model.problem != nil)
      #expect(model.budgetText == text, "What was typed stays, so it can be corrected")
      #expect(store.current.weeklyBudgetUSD == 20)
    }
    model.resetBudgetText()
    #expect(model.problem == nil)
    #expect(BudgetInput.parse(model.budgetText) == 20)
  }

  @Test func steppingStaysInRange() {
    let store = InMemorySettingsStore()
    let model = model(store)
    for _ in 0..<10 { model.stepBudget(by: -1) }
    #expect(store.current.weeklyBudgetUSD == 1)
    model.stepBudget(by: 1000)
    #expect(store.current.weeklyBudgetUSD == 1000)
  }

  /// What the field shows has to be readable by the field, in every region.
  @Test(arguments: [1.0, 12.5, 20, 1000])
  func theFieldUnderstandsItsOwnText(_ amount: Double) {
    #expect(BudgetInput.parse(BudgetInput.money(amount)) == amount)
  }

  @Test func readsTheAmountsItShows() async {
    let tracker = MockUsageTracker()
    await tracker.record(UsageEvent(taskID: TaskID(), model: "m", usage: TokenUsage(), costUSD: 5))
    let weeks = [WeeklySpend(start: .distantPast, usd: 5)]
    let model = UsageModel(
      settings: SettingsMirror(InMemorySettingsStore()), usage: tracker, history: { weeks })
    await model.refresh()
    #expect(model.snapshot.weekUSD == 5)
    #expect(model.fraction == 0.25)
    #expect(model.weeks == weeks)
  }

  @Test func tinyAmountsDoNotLookFree() {
    #expect(BudgetInput.spent(0.004) != BudgetInput.spent(0))
  }
}
