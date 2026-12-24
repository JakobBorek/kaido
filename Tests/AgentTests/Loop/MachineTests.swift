import Testing
import WingsuitCore

@testable import Agent

private func call(_ id: String, _ action: AgentAction = .computer(.type(text: "x"))) -> ToolCall {
  ToolCall(id: id, action: action)
}

private func turn(_ calls: [ToolCall], _ reason: StopReason = .toolUse) -> AssistantTurn {
  AssistantTurn(
    providerID: "p", model: "m", rawContent: .init(), text: "", toolCalls: calls,
    stopReason: reason)
}

/// Effects by name, which is all most tests need.
private func names(_ effects: [TaskMachine.Effect]) -> [String] {
  effects.map { effect in
    switch effect {
    case .assemble(let attempt): "assemble \(attempt)"
    case .cancelAssembly: "cancelAssembly"
    case .run(let call): "run \(call.id)"
    case .skipped(let call): "skip \(call.id)"
    case .interruptCall: "interrupt"
    case .cancelReply: "cancelReply"
    case .dropRequest: "drop"
    case .drainReply: "drain"
    case .commit(let exchange):
      "commit \(exchange.ledger.results.map { $0.callID + ($0.result.isError ? "!" : "") })"
    }
  }
}

@Suite struct TaskMachineTests {
  private func exchanging(calls: Int = 0) -> TaskMachine {
    var machine = TaskMachine()
    _ = machine.proceed()
    _ = machine.send(attempt: 1)
    for number in 0..<calls { _ = machine.received(call("c\(number + 1)"), attempt: 1) }
    return machine
  }

  @Test func aTurnFromStartToEnd() {
    var machine = TaskMachine()
    #expect(machine.state == .thinking)
    #expect(names(machine.proceed()) == ["assemble 1"])
    #expect(names(machine.proceed()) == [], "one assembly at a time")
    let (wrong, right) = (machine.send(attempt: 2), machine.send(attempt: 1))
    #expect(!wrong && right)
    #expect(names(machine.received(call("a"), attempt: 1)) == ["run a"])
    #expect(machine.state == .acting)
    #expect(names(machine.received(call("b"), attempt: 1)) == [], "strictly in order")
    #expect(names(machine.received(call("a"), attempt: 1)) == [], "a repeated call never runs")
    #expect(names(machine.completed("a", with: .ok)) == ["run b"])
    #expect(names(machine.completed("a", with: .ok)) == [], "answered once")
    #expect(names(machine.replyCompleted(turn([call("a"), call("b")]), attempt: 1)) == [])
    #expect(names(machine.completed("b", with: .ok)) == ["commit [\"a\", \"b\"]"])
    #expect(machine.step == .idle)
    #expect(names(machine.proceed()) == ["assemble 2"])
  }

  @Test func callsNamedOnlyAtTheEndStillRun() {
    var machine = exchanging()
    #expect(names(machine.replyCompleted(turn([call("a"), call("b")]), attempt: 1)) == ["run a"])
    #expect(names(machine.completed("a", with: .ok)) == ["run b"])
  }

  @Test func aFailureSkipsTheRestAndWhatStillArrives() {
    var machine = exchanging(calls: 3)
    #expect(
      names(machine.completed("c1", with: .failure("no"))) == ["skip c2", "skip c3", "drain"])
    #expect(names(machine.received(call("c4"), attempt: 1)) == ["skip c4"])
    #expect(names(machine.replyCut(attempt: 1)) == [#"commit ["c1!", "c2!", "c3!", "c4!"]"#])
  }

  @Test func anInterruptionBeforeAnyCallTakesTheRequestBack() {
    var machine = exchanging()
    let change = UnexpectedChange(reason: .dialog, region: nil, summary: "", at: .now())
    #expect(names(machine.interrupt(.surprise(change))) == ["drop"])
    #expect(machine.step == .idle && machine.exchange == nil)
    #expect(names(machine.proceed()) == ["assemble 2"])
    #expect(names(machine.received(call("late"), attempt: 1)) == [])
  }

  @Test func anInterruptionDuringACallWaitsForIt() {
    var machine = exchanging(calls: 2)
    #expect(names(machine.interrupt(.correction)) == ["skip c2", "interrupt", "drain"])
    #expect(names(machine.replyCompleted(turn([call("c1"), call("c2")]), attempt: 1)) == [])
    #expect(
      names(machine.completed("c1", with: .failure("cut"))) == [#"commit ["c1!", "c2!"]"#])
  }

  @Test func pausingAndGoingOn() {
    for reason in allReasons {
      var machine = exchanging(calls: 1)
      #expect(names(machine.hold(reason)) == ["interrupt", "drain"])
      #expect(machine.state == .paused(reason))
      #expect(names(machine.proceed()) == [])
      #expect(names(machine.completed("c1", with: .ok)) == [])
      // Going on cuts off what's left of the old reply.
      #expect(names(machine.lift { $0 == reason }) == ["cancelReply", #"commit ["c1"]"#])
      #expect(machine.isRunning)
      #expect(names(machine.proceed()) == ["assemble 2"])
    }
  }

  @Test func pausingInEveryStep() {
    var idle = TaskMachine()
    #expect(names(idle.hold(.userPaused)) == [])
    #expect(names(idle.lift { _ in true }) == [])
    #expect(names(idle.proceed()) == ["assemble 1"])
    #expect(names(idle.hold(.userPaused)) == ["cancelAssembly"])
    let isSentWhilePaused = idle.send(attempt: 1)
    #expect(!isSentWhilePaused)
    _ = idle.lift { _ in true }
    #expect(names(idle.proceed()) == ["assemble 2"])
    let isSent = idle.send(attempt: 2)
    #expect(isSent)
    #expect(names(idle.hold(.budget)) == ["drop"])
  }

  @Test func severalReasonsMustAllGo() {
    var machine = TaskMachine()
    _ = machine.hold(.userTookOver)
    _ = machine.hold(.waitingForAnswer("which?"))
    _ = machine.hold(.budget)
    #expect(machine.state == .paused(.budget))
    _ = machine.lift { $0 == .budget }
    #expect(machine.state == .paused(.waitingForAnswer("which?")))
    _ = machine.hold(.waitingForAnswer("who?"))
    #expect(machine.holds.count == 2, "a newer question replaces the older one")
    _ = machine.lift { $0.isQuestion }
    #expect(machine.state == .paused(.userTookOver))
    #expect(names(machine.proceed()) == [])
    _ = machine.lift { _ in true }
    #expect(machine.isRunning)
  }

  @Test func stoppingInEveryStep() {
    var idle = TaskMachine()
    #expect(names(idle.end(.stopped(.stopButton))) == [])
    var assembling = TaskMachine()
    _ = assembling.proceed()
    #expect(names(assembling.end(.stopped(.hotkey))) == ["cancelAssembly"])
    var thinking = exchanging()
    #expect(names(thinking.end(.stopped(.hardKill))) == ["cancelReply", "commit []"])
    var acting = exchanging(calls: 2)
    #expect(names(acting.end(.stopped(.quit))) == ["cancelReply", "skip c2", "interrupt"])
    #expect(names(acting.completed("c1", with: .notExecuted)) == [#"commit ["c1!", "c2!"]"#])
    var paused = exchanging(calls: 1)
    _ = paused.hold(.userPaused)
    #expect(names(paused.end(.stopped(.stopButton))) == ["cancelReply", "interrupt"])
    for var machine in [idle, assembling, thinking, acting, paused] {
      #expect(machine.state.isTerminal)
      #expect(names(machine.end(.finished(summary: "late"))) == [], "the first ending stands")
      #expect(names(machine.hold(.userPaused)) == [])
      #expect(names(machine.proceed()) == [])
      #expect(names(machine.lift { _ in true }) == [])
      #expect(names(machine.interrupt(.correction)) == [])
      #expect(machine.state.isTerminal)
    }
  }

  @Test func finishingKeepsReadingForTheCosts() {
    var machine = exchanging(calls: 1)
    #expect(names(machine.end(.finished(summary: "ok"))) == ["interrupt", "drain"])
    #expect(names(machine.completed("c1", with: .ok, ending: .finished)) == [])
    #expect(names(machine.replyCompleted(turn([call("c1")]), attempt: 1)) == [#"commit ["c1"]"#])
  }

  @Test func aBrokenStreamCountsOnlyWithCalls() {
    var fresh = exchanging()
    let (wasUsed, _) = fresh.replyBroke(.overloaded, attempt: 1)
    #expect(!wasUsed && fresh.step == .idle)
    var started = exchanging(calls: 2)
    let (used, effects) = started.replyBroke(.overloaded, attempt: 1)
    #expect(used && names(effects) == [])
    #expect(names(started.completed("c1", with: .ok)) == ["run c2"], "what arrived still runs")
    #expect(names(started.completed("c2", with: .ok)) == [#"commit ["c1", "c2"]"#])
  }

  @Test func theStateNamesWhatACallWaitsFor() {
    var machine = exchanging(calls: 1)
    let request = ReviewRequest(
      taskID: TaskID(), summary: "s", kind: .send, targetDescription: "t", source: .model)
    machine.setCallPhase(.queued, of: "c1")
    #expect(machine.state == .queued)
    machine.setCallPhase(.reviewing(request), of: "other")
    #expect(machine.state == .queued)
    machine.setCallPhase(.reviewing(request), of: "c1")
    #expect(machine.state == .needsReview(request) && machine.isReviewing)
    _ = machine.completed("c1", with: .ok)
    #expect(machine.state == .thinking)
  }

  private let allReasons: [PauseReason] = [
    .userTookOver, .userPaused, .budget, .waitingForAnswer("q"), .missingPermission(.accessibility),
    .userMustAct("m"), .connection("c"),
  ]

  /// 20,000 random lives of a task. Whatever happens in whatever order, the rules hold.
  @Test func rulesHoldInAnyOrder() {
    var random = SeededRandom(seed: 0xA6E7)
    for _ in 0..<20_000 {
      var machine = TaskMachine()
      var ran: Set<String> = []
      var running: String?
      var assembling: Int?
      var sent: Int?
      var next = 0
      func check(_ effects: [TaskMachine.Effect]) {
        for effect in effects {
          switch effect {
          case .run(let call):
            #expect(machine.isRunning, "nothing runs while paused or after the end")
            #expect(running == nil, "one call at a time")
            let isNew = ran.insert(call.id).inserted
            #expect(isNew, "a call runs once")
            running = call.id
          case .assemble(let attempt):
            #expect(machine.isRunning)
            assembling = attempt
          case .commit(let exchange):
            let ids = exchange.ledger.calls.map(\.id)
            #expect(exchange.ledger.results.map(\.callID) == ids, "one answer per call, in order")
            #expect(running == nil)
          default: break
          }
        }
      }
      for _ in 0..<Int.random(in: 1...40, using: &random) {
        switch Int.random(in: 0..<14, using: &random) {
        case 0, 1: check(machine.proceed())
        case 2:
          if let attempt = assembling, machine.send(attempt: attempt) { sent = attempt }
        case 3, 4, 5:
          next += 1
          // Sometimes the same call twice, but never across replies: those have IDs of their own.
          let number = Bool.random(using: &random) ? next : max(1, next - 1)
          let id = "r\(sent ?? 0)c\(number)"
          check(machine.received(call(id), attempt: sent ?? 0))
        case 6, 7, 8:
          guard let id = running else { continue }
          running = nil
          let result = Int.random(in: 0..<4, using: &random) == 0 ? ActionResult.failure("x") : .ok
          check(machine.completed(id, with: result))
        case 9: check(machine.replyCompleted(turn([]), attempt: sent ?? 0))
        case 10: check(machine.replyBroke(.overloaded, attempt: sent ?? 0).1)
        case 11: check(machine.hold(allReasons.randomElement(using: &random) ?? .userPaused))
        case 12:
          let reason = machine.holds.randomElement(using: &random)
          check(machine.lift { $0 == reason })
        default:
          switch Int.random(in: 0..<8, using: &random) {
          case 0: check(machine.end(.stopped(.stopButton)))
          case 1: check(machine.end(.finished(summary: "")))
          case 2...4: check(machine.interrupt(.correction))
          default: check(machine.replyCut(attempt: sent ?? 0))
          }
        }
      }
    }
  }
}

/// The same sequence for the same seed, so a failure can be repeated.
struct SeededRandom: RandomNumberGenerator {
  private var state: UInt64
  init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
