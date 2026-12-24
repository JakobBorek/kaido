import CoreGraphics
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Actuation

@Suite struct InterruptionTests {
  enum Way: Sendable, CaseIterable { case interrupt, cancel }

  /// Stops every action at every point where it waits, which is between any two of its events.
  @Test(arguments: Sample.all, Way.allCases)
  func atEveryPointNothingStaysPressed(_ sample: Sample, _ way: Way) async throws {
    let calm = Rig()
    for action in sample.setup { try await calm.run(action, .balanced) }
    let waits = Locked(0)
    calm.clock.onWait { waits.value = $0 }
    try await calm.run(sample.action, .balanced)
    let undisturbed = calm.sink.log
    try #require(waits.value > 0)

    for point in 1...waits.value {
      let rig = Rig()
      for action in sample.setup { try await rig.run(action, .balanced) }
      let task = Locked<Task<ActuationReceipt, any Error>?>(nil)
      let countAfterwards = Locked<Int?>(nil)
      rig.clock.onWait { [actuator = rig.actuator, sink = rig.sink] count in
        guard count == point else { return }
        switch way {
        case .interrupt: actuator.interrupt()
        case .cancel:
          // The task is stored a moment after it starts.
          while task.value == nil { usleep(10) }
          task.value?.cancel()
        }
        countAfterwards.value = sink.count
      }
      task.value = Task { try await rig.actuator.perform(sample.action, speed: .balanced) }
      let result = await task.value?.result
      rig.clock.onWait(nil)

      #expect(rig.sink.count == countAfterwards.value, "nothing follows once it's stopped")
      #expect(stillPressed(after: rig.sink.events).isEmpty, "point \(point): \(rig.sink.log)")
      switch (result, way) {
      case (.failure(let error), .interrupt): #expect(error as? ActuationError == .interrupted)
      case (.failure(let error), .cancel): #expect(error is CancellationError)
      // Stopped after its last event, the action has happened, and saying otherwise would be wrong.
      default: #expect(rig.sink.log.hasPrefix(undisturbed), "point \(point)")
      }
      #expect(try await rig.log(.key(chord: "Escape", count: 1)) == "53+ 53-", "works again")
    }
  }

  /// The same with real threads, a real clock and one actuator for everything.
  @Test(.timeLimit(.minutes(5))) func aThousandRandomInterruptionsLeaveNothingPressed() async throws
  {
    let clock = SystemActuationClock()
    let sink = RecordingSink(clock: clock)
    let actuator = EventActuator(
      sink: sink, clock: clock, keyboards: FixedKeyboard(keyboard: Keyboard(active: .us)))
    var random = SystemRandomNumberGenerator()
    var interrupted = 0
    for round in 1...1000 {
      let sample = Sample.all[Int.random(in: 0..<Sample.all.count, using: &random)]
      let speed = Bool.random(using: &random) ? ActionSpeed.fast : .balanced
      async let outcome: Void = {
        for action in sample.setup + [sample.action] {
          _ = try await actuator.perform(action, speed: speed)
        }
      }()
      let delay = UInt32.random(in: 0...4000, using: &random)
      // A thread of its own, as in the app, where the event tap calls this.
      let countAfterwards = await withCheckedContinuation { continuation in
        Thread.detachNewThread {
          usleep(delay)
          actuator.interrupt()
          continuation.resume(returning: stillPressed(after: sink.events))
        }
      }
      do {
        try await outcome
      } catch {
        #expect(error as? ActuationError == .interrupted)
        interrupted += 1
      }
      // A setup step may have started after the interruption, and holds a button on purpose.
      actuator.interrupt()
      #expect(stillPressed(after: sink.events).isEmpty, "round \(round), \(sample)")
      _ = countAfterwards
      sink.clear()
    }
    #expect(interrupted > 500, "most rounds have to hit the action, \(interrupted) did")
    _ = try await actuator.perform(.key(chord: "super+s", count: 1), speed: .fast)
    #expect(sink.log == "55+ 1+[⌘] 1-[⌘] 55-")
  }

  @Test func anInterruptedClickGivesThePointerBack() async throws {
    let rig = Rig()
    // The first wait is before the press, the second before the release.
    rig.clock.onWait { [actuator = rig.actuator] in if $0 == 2 { actuator.interrupt() } }
    await #expect(throws: ActuationError.interrupted) {
      try await rig.run(
        .click(.left, count: 1, at: ScreenPoint(x: 10, y: 10), modifiers: .command))
    }
    #expect(rig.sink.log == "move@10,10 55+ 55- move@900,700")
  }

  @Test func anInterruptedDragIsTakenBack() async throws {
    let rig = Rig()
    let start = ScreenPoint(x: 100, y: 100)
    rig.clock.onWait { [actuator = rig.actuator, sink = rig.sink] in
      guard $0 == 15 else { return }
      // The user has just moved the mouse.
      sink.pointerLocation = ScreenPoint(x: 333, y: 222)
      actuator.interrupt()
    }
    await #expect(throws: ActuationError.interrupted) {
      try await rig.run(
        .drag(from: start, to: ScreenPoint(x: 800, y: 100), modifiers: .option), .balanced)
    }
    // ⌥ goes first, so that nothing is copied. Then the thing goes back to where it was, and the
    // pointer to where the user has it.
    let end = rig.sink.events.suffix(4).map(\.description)
    #expect(end == ["58-", "drag@100,100", "left-1@100,100", "move@333,222"])
  }

  @Test func interruptingWhenNothingRunsReleasesTheButton() async throws {
    let rig = Rig()
    rig.actuator.interrupt()
    #expect(rig.sink.events.isEmpty)
    try await rig.run(.mouseDown)
    rig.actuator.interrupt()
    #expect(rig.sink.log == "left+1@900,700 left-1@900,700")
    #expect(try await rig.log(.mouseUp) == "", "already released")
  }

  @Test func goingAwayReleasesTheButton() async throws {
    let clock = VirtualClock()
    let sink = RecordingSink(clock: clock)
    var actuator: EventActuator? = EventActuator(
      sink: sink, clock: clock, keyboards: FixedKeyboard(keyboard: Keyboard(active: .us)))
    _ = try await actuator?.perform(.mouseDown, speed: .fast)
    #expect(stillPressed(after: sink.events) == ["left"])
    actuator = nil
    // The last reference may still be on its way out of the actuator's queue.
    for _ in 0..<200 where !stillPressed(after: sink.events).isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(stillPressed(after: sink.events).isEmpty)
  }

  @Test func actionsAtTheSameTimeTakeTurns() async throws {
    let clock = SystemActuationClock()
    let sink = RecordingSink(clock: clock)
    let actuator = EventActuator(
      sink: sink, clock: clock, keyboards: FixedKeyboard(keyboard: Keyboard(active: .us)))
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<20 {
        group.addTask { _ = try await actuator.perform(.type("Ab"), speed: .fast) }
        group.addTask {
          _ = try await actuator.perform(.key(chord: "ctrl+c", count: 1), speed: .fast)
        }
      }
      try await group.waitForAll()
    }
    let log = sink.log + " "
    let typed = "56+ 0+[⇧] 0-[⇧] 56- 11+ 11- "
    let copied = "59+ 8+[⌃] 8-[⌃] 59- "
    let rest = log.replacingOccurrences(of: typed, with: "").replacingOccurrences(
      of: copied, with: "")
    #expect(rest == "", "one action's events never end up inside another's")
    #expect(log.count == 20 * (typed.count + copied.count))
  }

  @Test func waitingActionsAreInterruptedToo() async throws {
    let clock = SystemActuationClock()
    let sink = RecordingSink(clock: clock)
    let actuator = EventActuator(
      sink: sink, clock: clock, keyboards: FixedKeyboard(keyboard: Keyboard(active: .us)))
    let first = Task {
      try await actuator.perform(.holdKey(chord: "a", duration: .seconds(60)), speed: .fast)
    }
    while sink.count == 0 { try await Task.sleep(for: .milliseconds(1)) }
    let second = Task { try await actuator.perform(.type("never"), speed: .fast) }
    try await Task.sleep(for: .milliseconds(50))
    actuator.interrupt()
    await #expect(throws: ActuationError.interrupted) { try await first.value }
    await #expect(throws: ActuationError.interrupted) { try await second.value }
    #expect(sink.events.allSatisfy { $0.keyCode == 0 })
    #expect(stillPressed(after: sink.events).isEmpty)
  }

  @Test func cancellingAWaitingActionLeavesTheRunningOneAlone() async throws {
    let clock = SystemActuationClock()
    let sink = RecordingSink(clock: clock)
    let actuator = EventActuator(
      sink: sink, clock: clock, keyboards: FixedKeyboard(keyboard: Keyboard(active: .us)))
    let first = Task {
      try await actuator.perform(.holdKey(chord: "shift", duration: .seconds(1)), speed: .fast)
    }
    while sink.count == 0 { try await Task.sleep(for: .milliseconds(1)) }
    let second = Task { try await actuator.perform(.type("never"), speed: .fast) }
    try await Task.sleep(for: .milliseconds(50))
    second.cancel()
    try await Task.sleep(for: .milliseconds(20))
    #expect(sink.log == "56+", "still held")
    _ = try await first.value
    await #expect(throws: CancellationError.self) { try await second.value }
    #expect(sink.log == "56+ 56-")
  }

  /// `exit` runs no `deinit`. A real process quits here with ⌘ and the mouse button down.
  @Test func quittingTheAppReleasesEverything() async throws {
    let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
      let actuator = EventActuator(
        sink: PrintingSink(), clock: SystemActuationClock(),
        keyboards: FixedKeyboard(keyboard: Keyboard(active: .us)))
      _ = try await actuator.perform(.mouseDown, speed: .fast)
      Task {
        try await actuator.perform(.holdKey(chord: "super", duration: .seconds(60)), speed: .fast)
      }
      while PrintingSink.count.value < 2 { try await Task.sleep(for: .milliseconds(1)) }
      exit(0)
    }
    let output = String(decoding: result?.standardOutputContent ?? [], as: UTF8.self)
    let posted = output.split(separator: "\n").filter { $0.hasPrefix("posted ") }
    #expect(posted == ["posted 1", "posted 12", "posted 2", "posted 12"])
  }
}

/// Writes the types of the events it gets to standard output.
private struct PrintingSink: EventSink {
  static let count = Locked(0)
  var isPermitted: Bool { true }
  var isSecureInputActive: Bool { false }
  var pointerLocation: ScreenPoint? { ScreenPoint(x: 5, y: 5) }
  func post(_ event: CGEvent) {
    FileHandle.standardOutput.write(Data("posted \(event.type.rawValue)\n".utf8))
    Self.count.update { $0 += 1 }
  }
}
