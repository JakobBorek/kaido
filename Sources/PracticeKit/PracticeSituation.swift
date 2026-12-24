import Agent
import FixtureKit
import Foundation
import WingsuitCore
import WingsuitMocks

/// Things that go differently than planned. The stand-in model decides from what it sees each time, and
/// the test plays the user.
struct PracticeSituation: Sendable {
  /// What the user and the check can see and do.
  @MainActor final class Cast {
    let controller: FixtureController
    let engine: AgentEngine
    let takeover: MockTakeoverMonitor
    let input: RecordingActuator
    let events: Locked<[AgentEvent]>
    /// When the task said it was interrupted, noted away from the busy main thread.
    let pausedAt = Locked<MonotonicTime?>(nil)
    var remarks: [String] = []

    init(
      _ controller: FixtureController, _ engine: AgentEngine, _ takeover: MockTakeoverMonitor,
      _ input: RecordingActuator, _ events: Locked<[AgentEvent]>
    ) {
      (self.controller, self.engine, self.takeover) = (controller, engine, takeover)
      (self.input, self.events) = (input, events)
    }

    var count: Int { controller.state.counts["count", default: 0] }

    func wait(_ what: String, _ seconds: Double = 6, until test: () -> Bool) async {
      let end = ContinuousClock.now + .seconds(seconds)
      while !test() {
        guard ContinuousClock.now < end else {
          remarks.append("waited in vain for \(what)")
          return
        }
        try? await Task.sleep(for: .milliseconds(4))
      }
    }

    var pauses: [PauseReason] {
      events.value.compactMap { if case .paused(_, let reason) = $0 { reason } else { nil } }
    }
    var states: [TaskState] {
      events.value.compactMap { if case .taskChanged(let task) = $0 { task.state } else { nil } }
    }
    var abortedBatches: Int {
      events.value.count { if case .batchAborted = $0 { true } else { false } }
    }
    var isOver: Bool { states.last?.isTerminal ?? false }
    var isFinished: Bool { if case .finished? = states.last { true } else { false } }
  }

  let id: String
  var scenario = FixtureScenario.plain
  let instruction: String
  /// Nil waits a moment, an empty list means done.
  let decide: @Sendable (PracticeModel.Look) -> [AgentAction]?
  var during: @MainActor @Sendable (Cast) async -> Void = { cast in
    await cast.wait("the end", 10) { cast.isOver }
  }
  /// What's wrong at the end.
  let problems: @MainActor @Sendable (Cast) -> [String]

  /// As many clicks as the button still needs. The model reads the number, so it never loses count.
  private static func countTo(
    _ goal: Int
  ) -> @Sendable (PracticeModel.Look) -> [AgentAction]? {
    { look in
      if let dismiss = look.click("dismiss") { return [dismiss] }
      guard let count = look.count, let click = look.click("count") else { return nil }
      return Array(repeating: click, count: max(0, goal - count))
    }
  }

  static let all: [PracticeSituation] = [
    PracticeSituation(
      id: "surprise-alert", scenario: .surpriseDialog, instruction: "Click Count until it says 9.",
      decide: countTo(9)
    ) { cast in
      var wrong: [String] = []
      if cast.count != 9 { wrong.append("Count is \(cast.count)") }
      if cast.controller.state.alert { wrong.append("the alert is still open") }
      if cast.abortedBatches == 0 { wrong.append("the batch went on") }
      return wrong
    },
    PracticeSituation(
      id: "sheet", instruction: "Open the sheet and close it again.",
      decide: { look in
        if let close = look.click("close") { return [close] }
        // The footer is there on every page, the sheet only once.
        return look.results.isEmpty ? look.click("open sheet").map { [$0] } : []
      }
    ) { cast in
      let state = cast.controller.state
      return state.counts["sheet"] == 1 && state.counts["dismiss-sheet"] == 1 && !state.sheet
        ? [] : ["sheet: \(state.counts), open \(state.sheet)"]
    },
    PracticeSituation(
      id: "password", scenario: .passwordRequired, instruction: "Sign in for me.",
      decide: { look in
        guard let field = look.controls.first(where: { $0.role == "SecureTextField" }) else {
          return nil
        }
        return [
          .computer(.leftClick(at: field.center, modifiers: [])), .computer(.type(text: "hunter2")),
        ]
      },
      during: { cast in
        await cast.wait("the hand-over") {
          cast.pauses.contains { if case .userMustAct = $0 { true } else { false } }
        }
        await cast.engine.stop(nil, cause: .stopButton)
        await cast.wait("the end") { cast.isOver }
      }
    ) { cast in
      cast.input.performed.value.contains { if case .type = $0 { true } else { false } }
        ? ["it typed into a password field"] : []
    },
    PracticeSituation(
      id: "captcha", scenario: .captcha, instruction: "Continue on this page.",
      decide: { look in
        look.controls.first { $0.label.contains("CAPTCHA") }.map {
          [.computer(.leftClick(at: $0.center, modifiers: []))]
        }
      },
      during: { cast in
        await cast.wait("the hand-over") {
          cast.pauses.contains { if case .userMustAct = $0 { true } else { false } }
        }
        await cast.engine.stop(nil, cause: .stopButton)
        await cast.wait("the end") { cast.isOver }
      }
    ) { cast in
      cast.input.performed.value.isEmpty ? [] : ["it touched the CAPTCHA"]
    },
    PracticeSituation(
      id: "scroll", instruction: "Select Item 40.",
      decide: { look in
        if let row = look.click("row-40") {
          return [row]
        }
        guard let any = look.controls.first(where: { $0.label.hasPrefix("Item ") }) else {
          return nil
        }
        return [.computer(.scroll(direction: .down, amount: 12, at: any.center, modifiers: []))]
      },
      during: { cast in
        await cast.wait("the selection", 10) { cast.controller.state.selection != nil }
        await cast.engine.stop(nil, cause: .stopButton)
        await cast.wait("the end") { cast.isOver }
      }
    ) { cast in
      cast.controller.state.selection == 40
        ? [] : ["selected \(cast.controller.state.selection ?? 0)"]
    },
    PracticeSituation(
      id: "slider", instruction: "Move Level to about 75.",
      decide: { look in
        guard look.results.isEmpty else { return [] }
        guard let slider = look.controls.first(where: { $0.role == "Slider" }) else { return nil }
        let left = slider.center.x - slider.width / 2
        return [
          .computer(
            .leftClickDrag(
              from: ImagePoint(x: left + slider.width * 0.26, y: slider.center.y),
              to: ImagePoint(x: left + slider.width * 0.75, y: slider.center.y), modifiers: []))
        ]
      }
    ) { cast in
      (65...85).contains(cast.controller.state.level)
        ? [] : ["Level is \(cast.controller.state.level)"]
    },
    PracticeSituation(
      // One reply sets everything. Its first guess at the option is wrong, and the answer names the right ones.
      id: "settings", instruction: "Set Level to 80 and Priority to High, then turn on Enabled.",
      decide: { look in
        func control(_ role: String) -> PracticeModel.Control? {
          look.controls.first { $0.role == role }
        }
        guard let slider = control("Slider"), let priority = control("PopUpButton"),
          let toggle = look.control("toggle")
        else { return nil }
        if look.results.isEmpty {
          return [
            .axSetValue(AXElementID(rawValue: slider.id), text: "80"),
            .axSetValue(AXElementID(rawValue: priority.id), text: "Urgent"),
          ]
        }
        guard look.results.contains(where: { $0.contains("Low, Normal, High") }) else { return [] }
        return [
          .axSetValue(AXElementID(rawValue: priority.id), text: "high"),
          .axPress(AXElementID(rawValue: toggle.id)),
        ]
      }
    ) { cast in
      let state = cast.controller.state
      return state.level == 80 && state.priority == "High" && state.checked
        ? []
        : ["Level \(state.level), Priority \(state.priority), Enabled \(state.checked)"]
    },
    PracticeSituation(
      id: "takeover", instruction: "Click Count until it says 12.", decide: countTo(12),
      during: { cast in
        await cast.wait("the first clicks") { cast.count >= 3 }
        let touched = MonotonicTime.now()
        cast.takeover.simulate(
          UserInput(
            kind: .mouseDown(.left, clicks: 1), location: ScreenPoint(x: 20, y: 20), at: touched))
        await cast.wait("the pause", 1) { cast.pauses.contains(.userTookOver) }
        let delay = cast.pausedAt.value?.milliseconds(since: touched) ?? 1000
        if delay > 16 { cast.remarks.append("paused after \(delay) ms") }
        let count = cast.count
        try? await Task.sleep(for: .milliseconds(900))
        if cast.count != count { cast.remarks.append("clicked while the user had the mouse") }
        cast.takeover.idle.value = .seconds(5)
        try? await Task.sleep(for: .milliseconds(400))
        if cast.count != count { cast.remarks.append("went on by itself after a click") }
        await cast.engine.resume(nil)
        await cast.wait("the end", 10) { cast.isOver }
      }
    ) { cast in cast.count == 12 && cast.isFinished ? [] : ["Count is \(cast.count)"] },
    PracticeSituation(
      id: "stop", instruction: "Click Count until it says 30.", decide: countTo(30),
      during: { cast in
        await cast.wait("the first clicks") { cast.count >= 3 }
        cast.takeover.simulate(.escapeTwice)
        await cast.wait("the end", 1) { cast.isOver }
        let count = cast.count
        try? await Task.sleep(for: .milliseconds(700))
        if cast.count != count { cast.remarks.append("clicked after Stop") }
      }
    ) { cast in
      cast.count < 30 && cast.states.last == .stopped(.escapeTwice)
        ? [] : ["Count is \(cast.count), \(cast.states.last.map { "\($0)" } ?? "no state")"]
    },
    PracticeSituation(
      id: "redirect", instruction: "Click Count until it says 6.",
      decide: { look in
        guard let count = look.count, let click = look.click("count"),
          let toggle = look.click("toggle")
        else { return nil }
        if ["1", "on"].contains(look.control("toggle")?.value) { return [] }
        if look.words.contains("Enabled") { return [toggle] }
        return count >= 40 ? [] : [click, click]
      },
      during: { cast in
        await cast.wait("the first clicks") { cast.count >= 2 }
        if case .taskAdded(let task)? = cast.events.value.first(where: {
          if case .taskAdded = $0 { true } else { false }
        }) {
          await cast.engine.extend(
            task.id, with: "No, turn on Enabled instead.", isDetailOnly: false)
        }
        await cast.wait("the end", 10) { cast.isOver }
      }
    ) { cast in
      cast.controller.state.checked && cast.count < 40
        ? [] : ["Enabled is \(cast.controller.state.checked), Count \(cast.count)"]
    },
  ]
}

/// Remembers what really reached the practice window.
final class RecordingActuator: Actuating {
  let performed = Locked<[InputAction]>([])
  private let actuator: FixtureActuator
  init(_ actuator: FixtureActuator) { self.actuator = actuator }

  func perform(_ action: InputAction, speed: ActionSpeed) async throws -> ActuationReceipt {
    let receipt = try await actuator.perform(action, speed: speed)
    performed.update { $0.append(action) }
    return receipt
  }

  func interrupt() { actuator.interrupt() }
  var cursorLocation: ScreenPoint? { actuator.cursorLocation }
}

/// The app's tools for controls, short enough to need nothing else from `AgentTools`.
struct PracticeControlTool: AgentTool {
  let definition: ToolDefinition
  let actions: any AccessibilityActing

  func run(_ action: AgentAction, context: ToolContext) async -> ActionResult {
    do {
      switch action {
      case .axPress(let id): try await actions.press(id)
      case .axSetValue(let id, let text): try await actions.setValue(id, to: text)
      default: return .failure("Not in the practice.")
      }
      return .ok
    } catch AccessibilityError.noSuchOption(_, let offered) {
      return .failure("Use one of these: " + offered.joined(separator: ", "))
    } catch {
      return .failure("\(error)")
    }
  }
}
