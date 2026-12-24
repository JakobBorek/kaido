import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Synchronization
import WingsuitCore

/// Notices the user's own input with an event tap, and hands control back within the same event.
public final class TakeoverMonitor: TakeoverMonitoring {
  private struct State {
    var logic = TakeoverLogic()
    var modifiers: KeyModifiers = []
    var handlers: [@Sendable (UserInput) -> Void] = []
    var tap: EventTap?
    var isForUs: (@Sendable (CGEvent, CGEventType) -> Bool)?
    /// The button went down on one of the app's windows, so the drag that follows is the app's too.
    var pressIsForUs = false
  }

  private let state = Mutex(State())
  private let inputFeed = Broadcaster<UserInput>()
  private let signals = Broadcaster<StopSignal>()

  public init() {}

  deinit {
    state.withLock { $0.tap }?.stop()
  }

  public func start() async throws {
    if state.withLock({ $0.tap?.isRunning ?? false }) { return }
    let tap = EventTap.start(ObservedEvent.watchedTypes) { [weak self] type, event in
      self?.handle(type, event)
    }
    guard let tap else { throw ActuationError.notPermitted }
    let old = state.withLock { state in
      defer { state.tap = tap }
      return state.tap
    }
    old?.stop()
  }

  public func stop() async {
    let tap = state.withLock { state in
      defer { state.tap = nil }
      return state.tap
    }
    tap?.stop()
  }

  public func onTakeover(_ handler: @escaping @Sendable (UserInput) -> Void) {
    state.withLock { $0.handlers.append(handler) }
  }

  public func inputs() -> AsyncStream<UserInput> { inputFeed.subscribe() }

  public func stopSignals() -> AsyncStream<StopSignal> { signals.subscribe() }

  public var idleTime: Duration {
    let (last, isHolding, isRunning) = state.withLock {
      ($0.logic.lastInputAt, $0.logic.isHolding, $0.tap?.isRunning ?? false)
    }
    if isRunning, isHolding { return .zero }
    if isRunning, let last { return max(.zero, MonotonicTime.now() - last) }
    // Without a tap, ask the system about the hardware itself.
    let kinds: [CGEventType] = [
      .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .keyDown, .scrollWheel,
    ]
    let seconds = kinds.map {
      CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0)
    }
    return .seconds(seconds.min() ?? 0)
  }

  public func setTextFieldHasDraft(_ hasDraft: Bool) {
    state.withLock { $0.logic.textFieldHasDraft = hasDraft }
  }

  /// Tells the user's clicks and keys for the app itself from those for other apps. Called on the tap's
  /// thread, only for presses.
  public func setOwnInput(_ isForUs: @escaping @Sendable (CGEvent, CGEventType) -> Bool) {
    state.withLock { $0.isForUs = isForUs }
  }

  /// A click that looked like one on the app's window went through a transparent part of it.
  public func clickedElsewhere(_ event: CGEvent) {
    guard state.withLock({ $0.pressIsForUs }) else { return }
    handle(event.type, event, isElsewhere: true)
  }

  /// Connect this to `HotkeyCenter.onHardKill`.
  public func hardKill() { signals.send(.hardKill) }

  /// Runs on the tap's thread. The takeover handlers come first; everything else can wait.
  func handle(_ type: CGEventType, _ event: CGEvent, isElsewhere: Bool = false) {
    let isPress = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].contains(type)
    let check = isPress && !isElsewhere ? state.withLock { $0.isForUs } : nil
    let isForUs = check?(event, type) ?? false
    let (observed, verdict, handlers) = state.withLock {
      state -> (ObservedEvent?, TakeoverLogic.Verdict, [@Sendable (UserInput) -> Void]) in
      guard var observed = ObservedEvent(type, event, previousModifiers: state.modifiers) else {
        return (nil, [], [])
      }
      if isPress, type != .keyDown, !observed.isOurs { state.pressIsForUs = isForUs }
      switch observed.kind {
      case .dragged, .mouseUp: observed.isForUs = state.pressIsForUs
      default: observed.isForUs = isForUs
      }
      state.modifiers = observed.modifiers
      let verdict = state.logic.handle(observed)
      return (observed, verdict, verdict.contains(.takeover) ? state.handlers : [])
    }
    guard let observed, !observed.isOurs else { return }
    let hasListeners = inputFeed.subscriberCount > 0
    if !handlers.isEmpty || hasListeners {
      var input = UserInput(observed, event: event, isSecureInput: IsSecureEventInputEnabled())
      input.isForApp = observed.isForUs
      for handler in handlers { handler(input) }
      if hasListeners { inputFeed.send(input) }
    }
    if verdict.contains(.escapeTwice) { signals.send(.escapeTwice) }
  }
}
