import Foundation
import Testing

@testable import WingsuitCore

@Suite struct ModelChoiceTests {
  private let listed = [
    "gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6-luna", "gpt-5.6-luna", "gpt-6.3-astra",
  ]

  private func onPlan() -> WingsuitSettings {
    var settings = WingsuitSettings()
    settings.engine = .custom
    settings.customEndpoint = ChatGPTPlan.endpoint(model: ChatGPTPlan.usualModel)
    settings.customEndpoint?.offer(listed)
    return settings
  }

  @Test func everyModelSaysHowQuickItIs() {
    #expect(
      onPlan().modelChoices.map(\.label) == [
        "GPT-6.1 Terra (fastest, 4.0 s)", "GPT-6.2 Sol (smarter, 4.2 s)",
        "GPT-6.3 Astra (smartest, 5.3 s)",
      ])
    #expect(
      WingsuitSettings().modelChoices.map(\.label) == [
        "Haiku 5.5 (fastest)", "Sonnet 5.6 (fast)", "Opus 5.6 (slower, smarter)",
        "Fable 5.2 (slowest, smartest)",
      ])
    // A newer one hasn't been measured.
    #expect(ModelChoice(id: "gpt-7-terra").label == "GPT-7 Terra (fastest)")
    #expect(ModelChoice(id: "something-else").label.hasSuffix(")") == false)
  }

  @Test func complexTasksGetTheSmarterModelByThemselves() {
    var settings = onPlan()
    #expect(settings.chosenModel == nil && ModelDefaults.isAutomatic(settings))
    #expect(settings.customEndpoint?.model == "gpt-6.1-terra")
    #expect(ModelDefaults.override(settings, isRoutine: true) == nil)
    #expect(ModelDefaults.override(settings, isRoutine: false) == "gpt-6.2-sol")

    settings.chosenModel = "gpt-6.3-astra"
    #expect(
      settings.customEndpoint?.model == "gpt-6.3-astra" && !ModelDefaults.isAutomatic(settings))
    #expect(ModelDefaults.override(settings, isRoutine: false) == nil)

    // A new list of models leaves the choice alone, unless the model is gone.
    settings.customEndpoint?.offer(listed)
    #expect(settings.chosenModel == "gpt-6.3-astra")
    settings.customEndpoint?.offer(["gpt-6.4-terra", "gpt-6.4-sol"])
    #expect(settings.chosenModel == nil && settings.customEndpoint?.model == "gpt-6.4-terra")
  }

  @Test func theSmallestOneIsOnlyForWhoHasNothingElse() {
    #expect(ModelChoice.newest(of: listed).contains { $0.contains("luna") } == false)
    #expect(ModelChoice.newest(of: ["gpt-6-luna", "gpt-5.6-luna"]) == ["gpt-6-luna"])
  }

  @Test func theVoiceChoosesToo() {
    var settings = onPlan()
    #expect(settings.applyModel(.better).contains("GPT-6.2 Sol"))
    _ = settings.applyModel(.usual)
    #expect(settings.applyModel(.faster).contains("GPT-6.1 Terra"))
    #expect(settings.applyModel(.faster).contains("already the fastest"))
    #expect(settings.applyModel(.best).contains("GPT-6.3 Astra"))
    #expect(settings.chosenModel == "gpt-6.3-astra")
    #expect(settings.applyModel(.usual).contains("GPT-6.2 Sol for the rest"))
    #expect(settings.chosenModel == nil && settings.claudeModel == nil)
  }

  @Test func theChoiceIsKept() throws {
    let settings = onPlan()
    let saved = try JSONEncoder().encode(settings)
    #expect(try JSONDecoder().decode(WingsuitSettings.self, from: saved) == settings)
  }
}
