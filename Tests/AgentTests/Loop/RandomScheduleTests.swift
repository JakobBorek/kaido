import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// Posts nothing, but looks closely at everything it's asked to post. Like the real actuator it
/// checks for cancellation before the first event.
final class AuditingActuator: Actuating {
  let inner: MockActuator
  /// Broken promises, in words.
  let violations = Locked<[String]>([])
  /// The user has the mouse and hasn't let go.
  let isUserDriving = Locked(false)
  let isStopped = Locked(false)
  private let state = Mutex((running: 0, sent: 0, typed: ""))
  private let approvals: @Sendable () -> Int

  init(_ inner: MockActuator, approvals: @escaping @Sendable () -> Int) {
    self.inner = inner
    self.approvals = approvals
  }

  func perform(_ action: InputAction, speed: ActionSpeed) async throws -> ActuationReceipt {
    try Task.checkCancellation()
    audit(action)
    state.withLock { $0.running += 1 }
    defer { state.withLock { $0.running -= 1 } }
    let receipt = try await inner.perform(action, speed: speed)
    // Only successful mock operations reach the field. A failed operation
    // must not contribute characters to the simulated text.
    let leaked = state.withLock { state in
      switch action {
      case .type(let text): state.typed += text
      case .key(let chord, let count) where chord.count == 1:
        state.typed += String(repeating: chord, count: count)
      default: break
      }
      return state.typed.contains("secret")
    }
    if leaked { violations.update { $0.append("typed a secret") } }
    return receipt
  }

  func replaceField(with text: String) {
    state.withLock { $0.typed = text }
  }

  private func audit(_ action: InputAction) {
    let approved = approvals()
    var problems: [String] = []
    state.withLock { state in
      if state.running > 0 { problems.append("two actions at once: \(action)") }
      switch action {
      case .click(_, _, let point?, _):
        if AXSnapshot.notes["e3"]?.frame.contains(point) == true {
          state.sent += 1
          if state.sent > approved { problems.append("sent without an approval of its own") }
        }
      default: break
      }
    }
    if isUserDriving.value { problems.append("acted while the user was driving: \(action)") }
    if isStopped.value { problems.append("acted after the stop: \(action)") }
    violations.update { $0 += problems }
  }

  func interrupt() { inner.interrupt() }
  var cursorLocation: ScreenPoint? { inner.cursorLocation }
}

/// One random life of a task: a model that does anything, a connection that breaks, a screen full of
/// surprises and a user who can't make up their mind.
private struct Schedule {
  let seed: UInt64

  private static func action(_ random: inout SeededRandom) -> AgentAction {
    let pool: [AgentAction] = [
      .type("a"), .type("hello "), .key("Return"), .key("b"), .click("e1"), .click("e1"),
      .click("e3"), .click("e3"), .axPress("e1"), .axSetValue("e2", text: "value"),
      .type("my secret"), .type("sec"), .type("ret"), .computer(.screenshot),
      .computer(.wait(.milliseconds(200))),
      .computer(.zoom(region: ImageRect(x0: 1, y0: 1, x1: 90, y1: 90))),
      .say(text: "Working on it"), .findFiles(FileQuery(text: "x")), .askUser(question: "Which?"),
      .openApp(name: "Safari"), .computer(.leftMouseDown), .computer(.leftMouseUp),
      .computer(.leftClick(at: ImagePoint(x: 9999, y: 1), modifiers: [])), .done,
      .requestReview(
        ReviewDeclaration(summary: "Send", kind: .send, targetDescription: "the Send button")),
      .switchDisplay(index: 0), .annotate(AnnotateRequest(shapes: [])),
    ]
    return pool.randomElement(using: &random) ?? .done
  }

  private static func reply(_ random: inout SeededRandom, turn: Int) -> MockTurn {
    if turn > 7 { return .done() }
    var turn = MockTurn(
      actions: (0..<Int.random(in: 0...5, using: &random)).map { _ in action(&random) })
    turn.text = Bool.random(using: &random) ? "Thinking aloud" : ""
    // Calls trickle in, so that everything else can happen in between.
    if Bool.random(using: &random) {
      turn.delayBetweenCalls = .microseconds(Int.random(in: 1...1500, using: &random))
    }
    turn.firstDelay = .microseconds(Int.random(in: 0...1500, using: &random))
    let errors: [ProviderError] = [
      .streamInterrupted("cut"), .network("gone"), .overloaded, .server(status: 503, message: ""),
    ]
    if Int.random(in: 0..<4, using: &random) == 0 {
      turn.failure = (
        Int.random(in: 0...max(1, turn.actions.count), using: &random),
        errors.randomElement(using: &random) ?? .overloaded
      )
    }
    if Int.random(in: 0..<8, using: &random) == 0 {
      let reasons: [StopReason] = [
        .maxTokens, .pauseTurn, .schemaEnforcementFailed, .contextWindowExceeded, .other("x"),
        .refusal(category: nil, explanation: "No."),
      ]
      turn.stopReason = reasons.randomElement(using: &random)
    }
    return turn
  }

  /// Returns what went wrong.
  func run() async -> [String] {
    let random = Locked(SeededRandom(seed: seed))
    func pick(_ range: ClosedRange<Int>) -> Int {
      random.update { Int.random(in: range, using: &$0) }
    }
    let provider = MockProvider(respond: { request in
      random.update { Self.reply(&$0, turn: request.turn) }
    })
    let approvals = Locked<@Sendable () -> Int>({ 0 })
    let auditor = Locked<AuditingActuator?>(nil)
    let rig = EngineRig(
      provider: provider, reviews: pick(0...1) == 1 ? .approve : .cancel,
      clock: FastClock(scale: 1000),
      toolBodies: [
        "ax_set_value": { action, _ in
          if case .axSetValue("e2", let value) = action { auditor.value?.replaceField(with: value) }
          return .ok
        }
      ],
      adjust: { dependencies in
        guard let inner = dependencies.actuator as? MockActuator else { return }
        let actuator = AuditingActuator(inner, approvals: { approvals.value() })
        auditor.value = actuator
        dependencies.actuator = actuator
      })
    guard let auditor = auditor.value else { return ["no auditor"] }
    let reviewer = rig.reviewer
    approvals.value = {
      reviewer.sessions.value.count { $0.outcomeIfResolved?.isApproved == true }
    }
    if pick(0...2) == 0 { provider.advice.value = .required }

    let task = await rig.run("do something odd")
    var stopped: (performed: Int, presses: Int)?
    for _ in 0..<pick(2...12) {
      try? await Task.sleep(for: .microseconds(pick(0...3000)))
      switch pick(0...15) {
      case 0: await rig.engine.pause(task, reason: .userPaused)
      case 1, 2: await rig.engine.resume(pick(0...1) == 0 ? nil : task)
      // Submit would start an unrelated new task if this one finished
      // between events. All events here belong to this single task.
      case 3: await rig.engine.extend(task, with: "no, something else instead", isDetailOnly: false)
      case 4: await rig.engine.extend(task, with: "and one more thing", isDetailOnly: false)
      case 5: await rig.engine.extend(task, with: "the blue one", isDetailOnly: true)
      case 6: await rig.engine.answer(task, with: "the second")
      case 7:
        rig.watcher.verdicts.update {
          $0.append(
            .unexpected(
              UnexpectedChange(reason: .dialog, region: nil, summary: "A dialog.", at: .now())))
        }
      case 8: rig.watcher.verdicts.update { $0.append(.noVisibleChange) }
      case 9:
        rig.watcher.send(
          .appeared(
            WindowAppearance(
              kind: .dialog, title: "Sure?", frame: .zero, evidence: .both, at: rig.clock.now())))
      case 10: rig.actuator.errors.update { $0.append(.failed("bumped")) }
      case 11: rig.actuator.duration.value = .milliseconds(pick(0...4))
      case 12: rig.reviewer.answer.value = pick(0...1) == 0 ? .approve : .cancel
      case 13, 14:
        rig.touchMouse()
        try? await Task.sleep(for: .microseconds(300))
        // From here until the user lets go, nothing may be done. With a review open or after the
        // end, a touch means nothing.
        auditor.isUserDriving.value = await rig.state(of: task) == .paused(.userTookOver)
        try? await Task.sleep(for: .microseconds(pick(0...4000)))
        auditor.isUserDriving.value = false
        rig.letGo()
      default:
        guard pick(0...3) == 0 else { continue }
        await rig.engine.stop(pick(0...1) == 0 ? nil : task, cause: .stopButton)
        auditor.isStopped.value = true
        stopped = (rig.actuator.performed.value.count, rig.accessibility.actions.value.count)
      }
      if stopped != nil { break }
    }

    var problems: [String] = []
    if let stopped {
      try? await Task.sleep(for: .milliseconds(4))
      if rig.actuator.performed.value.count != stopped.performed
        || rig.accessibility.actions.value.count != stopped.presses
      {
        problems.append("something happened after the stop")
      }
      if let state = await rig.state(of: task), !state.isTerminal { problems.append("not stopped") }
    } else if await !finish(rig, task) {
      problems.append(
        "stuck in \(String(describing: await rig.state(of: task))) after \(provider.requests.value.count) requests"
      )
      await rig.engine.stop(nil, cause: .quit)
    }
    problems += auditor.violations.value
    problems += check(provider.requests.value, summaries: provider.summaries.value)
    problems += await check(rig, task)
    return problems
  }

  /// The user is patient now and answers everything. Then every task must come to its end.
  private func finish(_ rig: EngineRig, _ task: TaskID) async -> Bool {
    rig.letGo()
    rig.actuator.duration.value = .zero
    let deadline = ContinuousClock.now + .seconds(60)
    while ContinuousClock.now < deadline {
      switch await rig.state(of: task) {
      case nil: return true
      case let state? where state.isTerminal: return true
      case .paused(.waitingForAnswer): await rig.engine.answer(task, with: "yes")
      case .paused: await rig.engine.resume(task)
      default: break
      }
      try? await Task.sleep(for: .milliseconds(2))
    }
    return false
  }

  private func check(
    _ requests: [ModelRequest], summaries: [(before: Conversation, after: Conversation)]
  ) -> [String] {
    var problems = requests.flatMap { ConversationRules.problems(in: $0.conversation) }
    for (earlier, later) in zip(requests, requests.dropFirst()) {
      // A replacement summary can be exactly the same length as the previous one.
      // Require evidence of the provider's transformation even when history shrinks.
      let prefix = earlier.conversation.items.dropLast()
      if later.conversation.items.starts(with: prefix) { continue }
      // Another model can't continue the first one's reasoning, so it begins a new conversation.
      if later.modelOverride != earlier.modelOverride { continue }
      if !summaries.contains(where: {
        $0.after == later.conversation && $0.before.items.starts(with: prefix)
      }) {
        let before = earlier.conversation.items
        let after = later.conversation.items
        let different = zip(before, after).prefix { $0 == $1 }.count
        problems.append(
          "history changed at \(different), turn \(earlier.turn) [\(before.count)] to \(later.turn) [\(after.count)], summaries \(before.first?.isSummary == true) → \(after.first?.isSummary == true)"
        )
      }
    }
    return problems
  }

  /// Every call that began has ended, once, and none was answered twice.
  private func check(_ rig: EngineRig, _ task: TaskID) async -> [String] {
    // The listener may lag behind the engine a little.
    let deadline = ContinuousClock.now + .seconds(20)
    var problems: [String] = []
    repeat {
      problems = []
      var started: [String: Int] = [:]
      var finished: [String: Int] = [:]
      for event in rig.allEvents {
        if case .actionStarted(_, let record) = event { started[record.id, default: 0] += 1 }
        if case .actionFinished(_, let record) = event { finished[record.id, default: 0] += 1 }
      }
      for (id, count) in finished where count > 1 { problems.append("\(id) ended \(count) times") }
      for (id, count) in started where count > 1 { problems.append("\(id) began \(count) times") }
      for id in started.keys where finished[id] == nil { problems.append("\(id) never ended") }
      if problems.isEmpty { return [] }
      try? await Task.sleep(for: .milliseconds(5))
    } while ContinuousClock.now < deadline
    return problems
  }
}

@Suite struct RandomScheduleTests {
  @Test(.timeLimit(.minutes(15))) func theRulesHoldWhateverHappens() async {
    let environment = ProcessInfo.processInfo.environment
    let count = environment["WINGSUIT_SCHEDULES"].flatMap(Int.init) ?? 1000
    let first = environment["WINGSUIT_FIRST_SEED"].flatMap(UInt64.init) ?? 1
    let failures = Locked<[String]>([])
    await withTaskGroup(of: Void.self) { group in
      var seeds = (0..<UInt64(count)).map { first + $0 }.makeIterator()
      func next() {
        guard let seed = seeds.next() else { return }
        group.addTask {
          let problems = await Schedule(seed: seed).run()
          if !problems.isEmpty {
            failures.update { $0.append("seed \(seed): \(Array(Set(problems)).sorted())") }
          }
        }
      }
      for _ in 0..<8 { next() }
      while await group.next() != nil { next() }
    }
    #expect(failures.value.isEmpty, "\(failures.value.count) of \(count) failed")
    for failure in failures.value.sorted().prefix(12) { Issue.record("\(failure)") }
  }
}
