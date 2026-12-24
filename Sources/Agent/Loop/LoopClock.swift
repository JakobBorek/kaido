import Synchronization
import WingsuitCore

/// Where the loop gets its time from. Tests pass their own, so none has to wait for real seconds.
struct LoopClock: Sendable {
  var now: @Sendable () -> MonotonicTime
  /// Throws `CancellationError` when the waiting task is cancelled.
  var sleep: @Sendable (Duration) async throws -> Void

  /// Stands still while the Mac sleeps, like `MonotonicTime`.
  static let system = LoopClock(
    now: { .now() }, sleep: { try await Task.sleep(for: $0, clock: .suspending) })

  /// Waits for `operation`, but never past `limit` or the cancellation of the calling task. Nil
  /// means there was no answer in time.
  ///
  /// Accessibility calls, tools and animations belong to other modules and may ignore cancellation.
  /// A stop can't wait for them: whatever still runs finishes by itself and its result is dropped.
  func within<T: Sendable>(
    _ limit: Duration?, _ operation: @escaping @Sendable () async -> T
  ) async -> T? {
    let first = FirstAnswer<T>()
    let work = Task { first.give(await operation()) }
    let timer = limit.map { limit in
      Task {
        do { try await sleep(limit) } catch { return }
        first.give(nil)
      }
    }
    defer {
      work.cancel()
      timer?.cancel()
    }
    return await withTaskCancellationHandler {
      await first.value()
    } onCancel: {
      first.give(nil)
    }
  }
}

/// Hands over the first of several possible answers and ignores the rest.
private final class FirstAnswer<T: Sendable>: Sendable {
  private enum State {
    case open(CheckedContinuation<T?, Never>?)
    case answered(T?)
  }

  private let state = Mutex(State.open(nil))

  func give(_ answer: T?) {
    let waiting = state.withLock { state -> CheckedContinuation<T?, Never>? in
      guard case .open(let continuation) = state else { return nil }
      state = .answered(answer)
      return continuation
    }
    waiting?.resume(returning: answer)
  }

  func value() async -> T? {
    await withCheckedContinuation { continuation in
      let isAnswered = state.withLock { state in
        if case .answered = state { return true }
        state = .open(continuation)
        return false
      }
      guard isAnswered else { return }
      let answer = state.withLock { state -> T? in
        if case .answered(let answer) = state { return answer }
        return nil
      }
      continuation.resume(returning: answer)
    }
  }
}
