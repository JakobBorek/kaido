import Synchronization
import WingsuitCore

/// Claude's account can't pay at the moment. Until it's worth another try, tasks go to the user's plan, if they have one.
final class Outage: Sendable {
  private struct State {
    var until: MonotonicTime?
    var isTold = false
    /// The user isn't signed in there after all.
    var hasNoBackup = false
  }
  static let pause = Duration.seconds(600)
  private let state = Mutex(State())

  func begin(at now: MonotonicTime) {
    state.withLock { state in
      if state.until.map({ $0 < now }) ?? true { state.isTold = false }
      state.until = now + Self.pause
    }
  }

  func isOn(at now: MonotonicTime) -> Bool {
    state.withLock { state in !state.hasNoBackup && (state.until.map { now < $0 } ?? false) }
  }

  func backupFailed() { state.withLock { $0.hasNoBackup = true } }
  var hasBackup: Bool { state.withLock { !$0.hasNoBackup } }

  /// True once each time, so the user knows where their screen goes.
  func shouldTell() -> Bool {
    state.withLock { state in
      defer { state.isTold = true }
      return !state.isTold
    }
  }
}
