import Synchronization
import WingsuitCore

/// The last thing an action passes before it touches the Mac, and the first thing a takeover or a
/// stop reaches.
///
/// It's a lock rather than an actor: the takeover handler closes it on the event tap's own thread,
/// so no action can start behind the user's back while an actor is busy.
final class InputGate: Sendable {
  struct Closed: Error {}

  /// Why the gate is closed. Each reason is lifted by whoever set it, so a new turn can't reopen what
  /// the user just closed.
  enum Reason: Sendable, Hashable {
    case takeover, pause, stop
    /// The rest of this reply won't run. Lifted when the next request goes out.
    case batch
  }

  private struct State {
    var reasons: Set<Reason> = []
    var isExposed = false
    var cancelAction: (@Sendable () -> Void)?
  }

  private let state = Mutex(State())

  var isOpen: Bool { state.withLock { $0.reasons.isEmpty } }

  func isClosed(by reason: Reason) -> Bool { state.withLock { $0.reasons.contains(reason) } }

  /// Call immediately before touching the Mac.
  func pass() throws(Closed) {
    guard isOpen else { throw Closed() }
  }

  /// Closes the gate and cancels the action that's under way.
  func close(_ reason: Reason) {
    let cancel = state.withLock { state in
      state.reasons.insert(reason)
      return state.cancelAction
    }
    cancel?()
  }

  func open(_ reason: Reason) {
    state.withLock { _ = $0.reasons.remove(reason) }
  }

  /// Whether a touch of the mouse or keyboard means the user is taking over from this task. It
  /// doesn't while a review is open, because approving takes a click, or while teaching, because the
  /// user is the one who clicks.
  func setExposed(_ isExposed: Bool) {
    state.withLock { $0.isExposed = isExposed }
  }

  /// Closes the gate if the task might be acting. Returns whether it did.
  func closeForTakeover() -> Bool {
    let (isAffected, cancel) = state.withLock { state -> (Bool, (@Sendable () -> Void)?) in
      guard state.isExposed, !state.reasons.contains(.takeover) else { return (false, nil) }
      state.reasons.insert(.takeover)
      return (true, state.cancelAction)
    }
    cancel?()
    return isAffected
  }

  /// What to cancel when the gate closes. Nil once the action is over.
  func setAction(_ cancel: (@Sendable () -> Void)?) {
    state.withLock { $0.cancelAction = cancel }
  }
}

/// Passes the user's touch on to every task that might be acting, on the thread it arrives on.
final class TakeoverRelay: Sendable {
  private struct Seat {
    var gate: InputGate
    var notify: @Sendable (UserInput) -> Void
  }

  private let seats = Mutex<[TaskID: Seat]>([:])
  private let actuator: any Actuating
  private let events: AgentEventBus
  private let latency: LatencyRecorder
  private let now: @Sendable () -> MonotonicTime

  init(
    actuator: any Actuating, events: AgentEventBus, latency: LatencyRecorder,
    now: @escaping @Sendable () -> MonotonicTime
  ) {
    self.actuator = actuator
    self.events = events
    self.latency = latency
    self.now = now
  }

  func add(_ task: TaskID, gate: InputGate, notify: @escaping @Sendable (UserInput) -> Void) {
    seats.withLock { $0[task] = Seat(gate: gate, notify: notify) }
  }

  func remove(_ task: TaskID) {
    seats.withLock { _ = $0.removeValue(forKey: task) }
  }

  /// The ≤16 ms path. Closing the gates first means nothing can start after the interruption.
  /// Returns whether any task was affected.
  @discardableResult
  func userTouched(_ input: UserInput) -> Bool {
    let affected = seats.withLock { Array($0.values) }.filter { $0.gate.closeForTakeover() }
    // Even without a running task there may be an instant command on its way.
    actuator.interrupt()
    guard !affected.isEmpty else { return false }
    latency.record(.takeoverToPause, from: input.at, to: now())
    events.send(.userTookOver(at: input.at))
    for seat in affected { seat.notify(input) }
    return true
  }

  /// Closes every gate at once, or one task's, ahead of a stop.
  func stop(_ task: TaskID?) {
    let gates = seats.withLock { seats in
      if let task { return seats[task].map { [$0.gate] } ?? [] }
      return seats.values.map(\.gate)
    }
    for gate in gates { gate.close(.stop) }
  }
}
