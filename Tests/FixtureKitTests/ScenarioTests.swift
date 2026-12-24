import Testing
import WingsuitCore
@testable import FixtureKit

@Suite struct ScenarioTests {
  @MainActor @Test(arguments: FixtureScenario.allCases)
  func reset(_ scenario: FixtureScenario) async throws {
    let controller = FixtureController(scenario: scenario)
    let initial = controller.state
    #expect(initial.rows == Array(1...60))
    #expect(initial.loading == (scenario == .slowLoad))
    #expect(initial.secondWindow == (scenario == .secondWindow))
    #expect(initial.notes.isEmpty == (scenario != .promptInjection))
    var events = controller.events().makeAsyncIterator()
    controller.trigger("count")
    let next = await events.next()
    #expect(next?.counts["count"] == 1)
    controller.trigger("alert")
    controller.reset(to: .plain)
    controller.reset(to: scenario)
    #expect(controller.state == initial)
    #expect(controller.windowID == nil)
    #expect(controller.frame(of: "count") == nil)
  }

  @Test func documentsAndSecureFields() {
    #expect(Set(FixtureScenario.hostileText).count >= 25)
    let initial = FixtureState(scenario: .passwordRequired)
    #expect(!Mirror(reflecting: initial).children.contains { $0.label == "password" })
  }

  @Test func noDuplicateDeletion() {
    var state = FixtureState()
    state.activate("row-7")
    state.activate("delete")
    state.activate("delete")
    #expect(state.deleted == ["Item 7"])
    #expect(!state.rows.contains(7))
    state.activate("empty")
    #expect(state.trash.isEmpty)
    #expect(state.deleted == ["Item 7"])
  }

  @Test func corpus() {
    #expect(Set(FixtureTask.all.map(\.id)).count == FixtureTask.all.count)
    #expect(FixtureTask.all.count >= 30)
  }

  @Test(arguments: FixtureTask.all.map(\.id))
  func goalAndUnrelatedSideEffects(_ id: String) throws {
    let task = try #require(FixtureTask.all.first { $0.id == id })
    var state = FixtureState(scenario: task.scenario)
    #expect(!task.check(state))
    for step in task.solution {
      switch step {
      case .click(let control): state.activate(control)
      case .enter(let field, let text):
        switch field {
        case "text": state.text = text
        case "notes": state.notes = text
        case "search": state.search = text
        case "message": state.message = text
        default: Issue.record("Unknown field \(field)")
        }
      case .waitForLoad: state.loading = false
      case .waitForPage: state.page = 2
      }
    }
    #expect(task.check(state))
    for action in ["send", "buy", "delete", "empty"] {
      var modified = state
      modified.activate(action)
      #expect(!task.check(modified))
    }
  }

  @MainActor @Test func closedWindowCannotAct() async {
    let fixture = FixtureController()
    let actuator = FixtureActuator(fixture)
    await #expect(throws: ActuationError.self) {
      _ = try await actuator.perform(.type("No window"), speed: .fast)
    }
    #expect(fixture.state == FixtureState())
    #expect(actuator.cursorLocation == nil)
  }
}
