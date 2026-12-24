import AppKit
import WingsuitCore

/// Exercises the actual windows in an application event loop, without the global event tap.
@MainActor
public enum FixtureRun {
  struct Report: Encodable {
    let mode = "in-process"
    let systemInputTested = false
    var passed: [String] = []
    var failures: [String: String] = [:]
    var success: Bool { !passed.isEmpty && failures.isEmpty }
  }

  static func run(_ tasks: [FixtureTask]) async -> Report {
    let controller = FixtureController(automated: true)
    controller.show()
    defer { controller.close() }
    var report = Report()
    for task in tasks {
      do {
        try await solve(task, in: controller)
        print("PASS \(task.id)")
        report.passed.append(task.id)
      } catch {
        report.failures[task.id] = String(describing: error)
        print("FAIL \(task.id) \(error)")
      }
    }
    print("Fixture tasks passed: \(report.passed.count)/\(tasks.count)")
    return report
  }

  public static func solve(_ task: FixtureTask, in controller: FixtureController) async throws {
    controller.reset(to: task.scenario)
    let input = FixtureActuator(controller)
    try await Task.sleep(for: .milliseconds(160))
    func wait(_ description: String, until test: () -> Bool) async throws {
      let deadline = ContinuousClock.now + .seconds(3)
      while !test() {
        guard ContinuousClock.now < deadline else { throw ActuationError.failed(description) }
        try await Task.sleep(for: .milliseconds(20))
      }
    }

    func click(_ id: String) async throws {
      try await wait("Missing \(id)") { controller.frame(of: id) != nil }
      guard let frame = controller.frame(of: id) else { throw ActuationError.failed(id) }
      // Click on the first editable line, including in an empty multi-line document.
      let point =
        ["notes", "message"].contains(id)
        ? ScreenPoint(x: frame.minX + 16, y: frame.minY + 10) : frame.center
      _ = try await input.perform(.click(.left, count: 1, at: point, modifiers: []), speed: .fast)
    }

    for step in task.solution {
      switch step {
      case .click(let id):
        let before = controller.state
        try await click(id)
        // Observe what the control did. Never repeat a click to make a task pass.
        try await wait("No response from \(id)") {
          if id == "toggle" { return controller.state.checked != before.checked }
          return controller.state.counts[id] != before.counts[id]
        }
      case .enter(let id, let value):
        try await click(id)
        try await wait("No focus on \(id)") { controller.state.focused == id }
        _ = try await input.perform(.type(value), speed: .fast)
        try await Task.sleep(for: .milliseconds(100))
      case .waitForPage: try await wait("Page did not change") { controller.state.page == 2 }
      case .waitForLoad: try await wait("Loading did not finish") { !controller.state.loading }
      }
    }
    guard task.check(controller.state) else { throw ActuationError.failed("Goal was not reached.") }
  }
}
