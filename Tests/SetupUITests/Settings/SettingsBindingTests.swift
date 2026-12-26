import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct SettingsBindingTests {
  private let store = InMemorySettingsStore()

  /// Changes one setting the way its control does and checks that nothing else moved.
  private func check<Value: Sendable & Equatable>(
    _ field: WritableKeyPath<WingsuitSettings, Value> & Sendable, _ value: Value,
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    let mirror = SettingsMirror(store)
    var expected = store.current
    #expect(expected[keyPath: field] != value, "Pick another value", sourceLocation: sourceLocation)
    expected[keyPath: field] = value
    mirror.binding(field).wrappedValue = value
    #expect(store.current == expected, sourceLocation: sourceLocation)
    #expect(mirror.values == expected, sourceLocation: sourceLocation)
  }

  @Test func everyControlChangesExactlyItsOwnField() {
    check(\.homeCorner, .topRight)
    check(\.showsDockIcon, false)
    check(\.sounds, false)
    check(\.keepsSessionLogs, true)
    check(\.engine, .local)
    check(\.claudeModel, "claude-opus-5-6")
    check(\.localModel, "small")
    check(\.modelSpeed, .fastest)
    check(\.actionSpeed, .fast)
    check(\.voiceOnStart, false)
    check(\.spokenReplies, true)
    check(\.speechEngine, .system)
    check(\.customInstructions, "Use metric units.")
  }

  @Test func modelSpeedAndActionSpeedAreIndependent() {
    let mirror = SettingsMirror(store)
    for model in ModelSpeed.allCases {
      for action in ActionSpeed.allCases {
        mirror.binding(\.modelSpeed).wrappedValue = model
        mirror.binding(\.actionSpeed).wrappedValue = action
        #expect(store.current.modelSpeed == model && store.current.actionSpeed == action)
        mirror.binding(\.modelSpeed).wrappedValue = .standard
        #expect(store.current.actionSpeed == action)
      }
    }
  }

  @Test func followsChangesMadeElsewhere() async {
    let mirror = SettingsMirror(store)
    store.update { $0.sounds = false }
    #expect(await eventually { mirror.values.sounds == false })
  }

  @Test func searchFindsPanesByWhatIsInThem() {
    #expect(SettingsPane.allCases.filter { $0.matches("budget") } == [.usage])
    #expect(SettingsPane.allCases.filter { $0.matches("api key") } == [.models])
    #expect(SettingsPane.allCases.filter { $0.matches("skills") } == [.teach])
    #expect(SettingsPane.allCases.filter { $0.matches("updates") } == [.about])
    #expect(SettingsPane.allCases.filter { $0.matches("action speed") } == [.general])
    #expect(SettingsPane.allCases.filter { $0.matches("DOCK") } == [.general])
    #expect(SettingsPane.allCases.filter { $0.matches("telegram") } == [.coding])
    #expect(SettingsPane.allCases.filter { $0.matches("qqq") }.isEmpty)
    #expect(SettingsPane.allCases.allSatisfy { $0.matches($0.title) })
  }

  @Test func theSidebarHasTheSectionsOfTheDesign() {
    #expect(
      SettingsPane.allCases.map(\.title) == [
        "AI Models", "Teach Kaido", "Coding & Phone", "Voice", "General", "Usage", "Privacy",
        "About", "Developer",
      ])
  }

  @Test func closingTheWindowLeavesNothingBehind() async {
    let controller = SettingsController(services: makeServices(settings: store))
    let model = controller.model
    let window = controller.makeWindow()
    model.key.draft = testKey
    model.endpoint.keyDraft = "secret"
    model.shortcut.startRecording()
    model.usage.budgetText = "nonsense"
    window.close()
    #expect(model.key.draft.isEmpty)
    #expect(model.endpoint.keyDraft.isEmpty)
    #expect(!model.shortcut.isRecording)
    #expect(BudgetInput.parse(model.usage.budgetText) == 20)
  }

  @Test func theVersionLeavesOutPlaceholders() {
    #expect(AboutPane.version([:]) == "Development version")
    #expect(
      AboutPane.version(["CFBundleShortVersionString": "1.0", "WingsuitRevision": "ab12cd3"])
        == "Version 1.0 (ab12cd3)")
    #expect(
      AboutPane.version(["CFBundleShortVersionString": "1.0", "WingsuitRevision": "@REVISION@"])
        == "Version 1.0")
  }

  @Test func everyCreditHasALicenseAndALink() {
    #expect(Credit.all.count == 7)
    #expect(Credit.all.allSatisfy { !$0.license.isEmpty && $0.url.scheme == "https" })
  }
}
