import AppKit
import CoreGraphics
import Dispatch
import Synchronization
import WingsuitCore

/// Operates the mouse and keyboard with `CGEvent`s (§2.12, §2.13).
///
/// Each action becomes a plan of small steps, carried out by one thread, one action at a time. Every
/// event is posted under a lock, together with a check whether the action has been stopped and a
/// note of what's now held down. `interrupt()` takes the same lock, so once it returns, everything
/// has been let go and nothing more follows.
public final class EventActuator: Actuating {
  private let sink: any EventSink
  private let clock: any ActuationClock
  private let keyboards: any KeyboardProviding
  private let keyRepeat: KeyRepeat
  private let seed: UInt64?
  private let queue = DispatchQueue(label: "dev.wingsuit.actuator", qos: .userInteractive)
  private let state = Mutex(State())

  private struct State {
    let factory = EventFactory()
    var held = HeldInputs()
    /// Calls of `perform` that haven't returned yet.
    var runs: [Int: Run] = [:]
    var lastRun = 0
    /// The one whose events are going out.
    var playing: Int?
    var cursor: ScreenPoint?
    /// Where the last event put the pointer.
    var pointer: ScreenPoint?
    /// Where the user's pointer goes back to, while an action has borrowed it.
    var home: ScreenPoint?
    var keyboardType: UInt32?
  }

  private struct Run {
    let alarm = Alarm()
    var ending: Ending?
  }

  private enum Ending {
    case interrupted, cancelled

    var error: any Error {
      switch self {
      case .interrupted: ActuationError.interrupted
      case .cancelled: CancellationError()
      }
    }
  }

  /// Create it on the main thread if possible: the keyboard layout is then ready for the first key.
  public convenience init() {
    SystemKeyboard.shared.prepare()
    self.init(
      sink: SystemEventSink(), clock: SystemActuationClock(), keyboards: SystemKeyboard.shared,
      keyRepeat: KeyRepeat(delay: NSEvent.keyRepeatDelay, interval: NSEvent.keyRepeatInterval))
  }

  /// `seed` makes the typing rhythm the same every time.
  init(
    sink: any EventSink, clock: any ActuationClock, keyboards: any KeyboardProviding,
    keyRepeat: KeyRepeat = KeyRepeat(delay: 0.4, interval: 0.03), seed: UInt64? = nil
  ) {
    self.sink = sink
    self.clock = clock
    self.keyboards = keyboards
    self.keyRepeat = keyRepeat
    self.seed = seed
    ExitGuard.shared.add(self)
  }

  deinit {
    state.withLock { letGo(&$0) }
  }

  public var cursorLocation: ScreenPoint? { state.withLock { $0.cursor } }

  /// The receipt's times are those of the action's own events. The pointer's way back and the rest
  /// that `ActionSpeed.pauseAfterAction` asks for come after them, before this returns.
  ///
  /// Throws `CancellationError` when the calling task is cancelled.
  public func perform(
    _ action: InputAction, speed: ActionSpeed
  ) async throws -> ActuationReceipt {
    try Task.checkCancellation()
    guard sink.isPermitted else { throw ActuationError.notPermitted }
    let run = state.withLock { state in
      state.lastRun += 1
      state.runs[state.lastRun] = Run()
      return state.lastRun
    }
    defer { state.withLock { _ = $0.runs.removeValue(forKey: run) } }
    return try await withTaskCancellationHandler {
      let keyboard = action.needsKeyboard ? await keyboards.current() : nil
      return try await withCheckedThrowingContinuation { continuation in
        queue.async {
          continuation.resume(with: Result { try self.play(action, speed, keyboard, run) })
        }
      }
    } onCancel: {
      cancel(run)
    }
  }

  public func interrupt() {
    let alarms = state.withLock { state in
      for run in state.runs.keys where state.runs[run]?.ending == nil {
        state.runs[run]?.ending = .interrupted
      }
      letGo(&state)
      return state.runs.values.map(\.alarm)
    }
    for alarm in alarms { alarm.ring() }
  }

  private func cancel(_ run: Int) {
    let alarm = state.withLock { state -> Alarm? in
      guard state.runs[run] != nil else { return nil }
      if state.runs[run]?.ending == nil { state.runs[run]?.ending = .cancelled }
      // An action that's still waiting for its turn holds nothing.
      if state.playing == run { letGo(&state) }
      return state.runs[run]?.alarm
    }
    alarm?.ring()
  }

  // MARK: Carrying out a plan

  /// Runs on the actuator's own queue and blocks it until the action is over.
  private func play(
    _ action: InputAction, _ speed: ActionSpeed, _ keyboard: Keyboard?, _ run: Int
  ) throws -> ActuationReceipt {
    let pacing = Pacing(speed)
    let start = clock.now()
    let seen = sink.pointerLocation
    let (alarm, planner) = try state.withLock { state in
      if let ending = state.runs[run]?.ending { throw ending.error }
      state.playing = run
      state.pointer = seen ?? state.pointer
      state.keyboardType = keyboard?.active.keyboardType
      let planner = ActionPlanner(
        pacing: pacing, keyRepeat: keyRepeat, variation: seed.map(Variation.init) ?? Variation(),
        keyboard: keyboard, cursor: state.cursor, pointer: state.pointer, held: state.held)
      return (state.runs[run]?.alarm ?? Alarm(), planner)
    }
    defer { state.withLock { $0.playing = nil } }

    let plan = try planner.plan(action)
    var first: MonotonicTime?
    var last = start
    var due = start
    for step in plan.steps {
      switch step.timing {
      case .rest(let duration): due = last + duration
      case .beat(let duration): due = max(due + duration, clock.now() + Self.largestBacklog)
      }
      if due > clock.now() { clock.wait(until: due, alarm: alarm) }
      if let time = try carryOut(step.act, of: run, entersText: plan.entersText) {
        first = first ?? time
        last = time
      }
    }
    guard let first else { return ActuationReceipt(firstEventAt: start, lastEventAt: start) }

    if plan.returnsPointer {
      clock.wait(until: last + pacing.linger, alarm: alarm)
      returnPointer(run)
    }
    clock.wait(until: last + pacing.pauseAfterAction, alarm: alarm)
    return ActuationReceipt(firstEventAt: first, lastEventAt: last)
  }

  /// After a hold-up, only this much is made up for. A Mac that wakes from sleep in the middle of a
  /// text shouldn't blurt out the rest at once.
  private static let largestBacklog = Duration.milliseconds(-50)

  /// Posts a step's event, unless the action was stopped in the meantime. Nil when there was
  /// nothing to post.
  private func carryOut(
    _ act: ActionPlan.Act, of run: Int, entersText: Bool
  ) throws -> MonotonicTime? {
    try state.withLock { state in
      if let ending = state.runs[run]?.ending { throw ending.error }
      // Before every event: a Tab in the middle of a text can lead into a password field.
      if entersText, sink.isSecureInputActive {
        letGo(&state)
        throw ActuationError.secureInputActive
      }
      do {
        switch act {
        case .keepPointer:
          state.home = nil
          return nil
        case .borrowPointer(let target):
          let pointer = state.pointer
          state.cursor = target
          guard pointer.map({ $0.distance(to: target) >= 0.5 }) ?? true else { return nil }
          state.home = state.home ?? pointer
          return try post(.pointer(to: target), &state)
        case .post(let event):
          if let location = event.location { state.cursor = location }
          return try post(event, &state)
        }
      } catch {
        letGo(&state)
        throw error
      }
    }
  }

  private func returnPointer(_ run: Int) {
    state.withLock { state in
      guard state.runs[run]?.ending == nil, let home = state.home else { return }
      state.home = nil
      _ = try? post(.pointer(to: home), &state)
    }
  }

  /// Posts one event and notes what it did. Only with the lock held.
  @discardableResult
  private func post(
    _ input: InputEvent, _ state: inout State
  ) throws(ActuationError) -> MonotonicTime {
    var held = state.held
    held.apply(input)
    let event = try state.factory.event(
      for: input, holding: held, pointer: state.pointer, keyboardType: state.keyboardType)
    state.held = held
    state.pointer = input.location ?? state.pointer
    let time = clock.now()
    sink.post(event)
    return time
  }

  /// Releases everything that's held and gives the pointer back. Only with the lock held.
  private func letGo(_ state: inout State) {
    if !state.held.isEmpty {
      // The user may be moving the mouse already, and looks for the pointer where the drag was.
      if state.held.isDragging(at: state.pointer) { state.home = nil }
      let seen = sink.pointerLocation
      for event in state.held.releases(pointer: state.pointer, seen: seen) {
        if (try? post(event, &state)) == nil { Log.actuation.error("A held input wasn't released") }
      }
    }
    if let home = state.home {
      state.home = nil
      _ = try? post(.pointer(to: home), &state)
    }
  }
}

extension InputAction {
  fileprivate var needsKeyboard: Bool {
    switch self {
    case .type, .key, .holdKey: true
    default: false
    }
  }
}

/// Lets go of everything when the app quits. `exit` doesn't run `deinit`, and a ⌘ that nobody
/// releases would make the Mac unusable.
private final class ExitGuard: Sendable {
  static let shared = ExitGuard()

  private struct Entry { weak var actuator: EventActuator? }
  private let entries = Mutex<[Entry]>([])

  private init() {
    atexit { ExitGuard.shared.letGo() }
  }

  func add(_ actuator: EventActuator) {
    entries.withLock { entries in
      entries.removeAll { $0.actuator == nil }
      entries.append(Entry(actuator: actuator))
    }
  }

  private func letGo() {
    for actuator in entries.withLock({ $0.compactMap(\.actuator) }) { actuator.interrupt() }
  }
}
