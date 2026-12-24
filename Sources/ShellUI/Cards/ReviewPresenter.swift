import AppKit
import Observation
import WingsuitCore

/// Events and the presenter can arrive in either order. Both use the same idempotent queue.
@MainActor
public final class ReviewPresenter: ReviewPresenting {
  private let state: ShellState
  private let showBar: @MainActor () -> Void

  public init(state: ShellState, showBar: @escaping @MainActor () -> Void) {
    self.state = state
    self.showBar = showBar
  }

  public func present(_ session: ReviewSession) async -> ReviewOutcome {
    if let outcome = session.outcomeIfResolved { return outcome }
    if Task.isCancelled { session.cancel(.taskStopped); return .cancelled(.taskStopped) }
    state.apply(.reviewOpened(session))
    if !state.isVisible { showBar() }
    let outcome = await session.outcome()
    state.apply(.reviewClosed(session.id, isApproved: outcome.isApproved))
    return outcome
  }
}

/// The session clock can start long before a queued card becomes visible. Also require a
/// fresh, uninterrupted wait in the foreground. NSEvent timestamps use system uptime.
@MainActor @Observable
final class ReviewInteraction {
  private var displayed: UUID?
  private var started: TimeInterval = 0
  private var mouseDown: UUID?
  private let now: () -> TimeInterval
  private let duration = ReviewSession.minimumWait.seconds

  init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
    self.now = now
  }

  func show(_ session: ReviewSession) {
    displayed = session.id
    started = now()
    mouseDown = nil
  }

  func hide(_ id: UUID) {
    guard displayed == id else { return }
    displayed = nil
    mouseDown = nil
  }

  func progress(_ session: ReviewSession) -> Double {
    guard displayed == session.id else { return 0 }
    let left = max(session.remainingWait.seconds, duration - (now() - started))
    return min(1, max(0, 1 - left / duration))
  }

  func ready(_ session: ReviewSession) -> Bool {
    progress(session) >= 1 && session.canApprove
  }

  private func accepts(_ event: NSEvent?, session: ReviewSession) -> Bool {
    guard let event, let cg = event.cgEvent, !SyntheticEvent.isSynthetic(cg),
      cg.getIntegerValueField(.eventSourceUnixProcessID) == 0,
      let panel = event.window as? BarPanel, panel.isVisible, panel.showsReview,
      event.timestamp >= started + duration, event.timestamp <= now(),
      ready(session)
    else { return false }
    return true
  }

  func noteMouseDown(_ event: NSEvent, session: ReviewSession) {
    mouseDown = event.type == .leftMouseDown && accepts(event, session: session) ? session.id : nil
  }

  func click(_ session: ReviewSession) {
    defer { mouseDown = nil }
    guard mouseDown == session.id, let event = NSApp.currentEvent, event.type == .leftMouseUp,
      accepts(event, session: session)
    else { return }
    try? session.approve(via: .approveButton)
  }

  func handle(_ event: NSEvent, session: ReviewSession) -> Bool {
    guard event.type == .keyDown, displayed == session.id,
      event.modifierFlags.isDisjoint(with: [.shift, .command, .control, .option])
    else { return false }
    if event.keyCode == 53 {
      if !event.isARepeat { session.cancel(.escapeKey) }
      return true
    }
    guard event.keyCode == 36 || event.keyCode == 76 else { return false }
    guard !event.isARepeat, event === NSApp.currentEvent, event.window?.isKeyWindow == true,
      accepts(event, session: session)
    else { return true }
    try? session.approve(via: .returnKey)
    return true
  }
}
