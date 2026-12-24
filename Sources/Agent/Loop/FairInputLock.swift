import Foundation
import Synchronization
import WingsuitCore

/// An input lock that lets the user's focus jump the queue. `InputLocking` has no way to say which
/// task that is, so locks that know adopt this as well.
protocol FocusAwareLocking: InputLocking {
  func setFocus(_ task: TaskID?)
}

/// The engine's default lock: first come, first served, with the focused task first.
public final class FairInputLock: InputLocking, FocusAwareLocking {
  private struct Waiter {
    var id: UUID
    var task: TaskID
    var continuation: CheckedContinuation<Bool, Never>
  }

  private struct State {
    var holder: TaskID?
    var focused: TaskID?
    var waiters: [Waiter] = []
  }

  private let state = Mutex(State())

  public init() {}

  public var holder: TaskID? { state.withLock { $0.holder } }

  func setFocus(_ task: TaskID?) { state.withLock { $0.focused = task } }

  public func acquire(for task: TaskID) async throws {
    let id = UUID()
    let isGranted = await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let answer = state.withLock { state -> Bool? in
          // The cancellation handler may have run before there was a waiter to remove.
          if Task.isCancelled { return false }
          if state.holder == nil || state.holder == task {
            state.holder = task
            return true
          }
          state.waiters.append(Waiter(id: id, task: task, continuation: continuation))
          return nil
        }
        if let answer { continuation.resume(returning: answer) }
      }
    } onCancel: {
      let waiter = state.withLock { state -> Waiter? in
        guard let index = state.waiters.firstIndex(where: { $0.id == id }) else { return nil }
        return state.waiters.remove(at: index)
      }
      waiter?.continuation.resume(returning: false)
    }
    guard isGranted else { throw CancellationError() }
  }

  public func release(by task: TaskID) async {
    let next = state.withLock { state -> Waiter? in
      guard state.holder == task else { return nil }
      guard !state.waiters.isEmpty else {
        state.holder = nil
        return nil
      }
      let index = state.waiters.firstIndex { $0.task == state.focused } ?? 0
      let next = state.waiters.remove(at: index)
      state.holder = next.task
      return next
    }
    next?.continuation.resume(returning: true)
  }
}
