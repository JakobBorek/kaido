import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct StyleModelTests {
  private struct Learner: StyleLearning {
    var result: Result<String, StyleError>
    func describe(_ samples: [String]) async throws -> String { try result.get() }
  }
  private func model(
    _ store: InMemorySettingsStore, _ result: Result<String, StyleError> = .success("Short.")
  ) -> StyleModel {
    StyleModel(settings: SettingsMirror(store), learner: Learner(result: result)) {
      $0.contains("password")
    }
  }

  @Test func learnsFromTextsAndLeavesTheRestToTheUser() async {
    let store = InMemorySettingsStore()
    let model = model(store)
    #expect(!model.canLearn)
    model.draft = "  hey Mia!  "
    #expect(model.add() && model.draft.isEmpty)
    #expect(store.current.writingStyle.samples == ["hey Mia!"])
    #expect(await eventually { model.canLearn })
    await model.learn()
    #expect(store.current.writingStyle.summary == "Short.")
    model.setSummary("Shorter.")
    #expect(store.current.writingStyle.summary == "Shorter.")
    model.remove("hey Mia!")
    #expect(store.current.writingStyle.samples.isEmpty)
  }

  @Test func nothingPrivateAndNothingTwice() async {
    let store = InMemorySettingsStore()
    let model = model(store)
    model.draft = "my password is x"
    #expect(!model.add() && model.problem != nil)
    model.draft = "hey"
    #expect(model.add())
    #expect(await eventually { !model.style.samples.isEmpty })
    model.draft = "hey"
    #expect(!model.add())
    #expect(store.current.writingStyle.samples == ["hey"])
  }

  @Test func aFailureKeepsWhatWasThere() async {
    let store = InMemorySettingsStore()
    store.update { $0.writingStyle = WritingStyle(summary: "Mine", samples: ["a"]) }
    let model = model(store, .failure(.limit))
    await model.learn()
    #expect(model.problem?.contains("limit") == true)
    #expect(store.current.writingStyle.summary == "Mine")
  }

  @Test func developerModeShowsItsPaneAndSteps() {
    let store = InMemorySettingsStore()
    #expect(
      !SettingsModel(services: makeServices(settings: store)).visiblePanes.contains(.developer))
    store.update { $0.isDeveloperMode = true }
    #expect(
      SettingsModel(services: makeServices(settings: store)).visiblePanes.contains(.developer))
    #expect(DeveloperModel.describe(.problem(nil, "No key"))?.contains("No key") == true)
    #expect(DeveloperModel.describe(.userWentIdle) == nil)
    let model = DeveloperModel(events: nil)
    for index in 0..<500 { model.add("\(index)") }
    #expect(model.lines.count == 400 && model.lines.last?.text == "499")
  }
}
