import Synchronization

/// Sends each value to every current subscriber. Thread-safe, and `send` never blocks or suspends.
///
/// Protocols in this package expose event feeds as `func events() -> AsyncStream<…>`. Back them
/// with a broadcaster so each call gets its own independent stream.
public final class Broadcaster<Element: Sendable>: Sendable {
  private struct State {
    var nextID = 0
    var isFinished = false
    var subscribers: [Int: AsyncStream<Element>.Continuation] = [:]
  }

  private let state = Mutex(State())

  public init() {}

  /// Returns a new stream of the values sent from now on. The subscription ends when the consuming
  /// task is cancelled, when the stream is released, or on `finish()`.
  ///
  /// Use `.bufferingNewest(1)` for feeds where only the latest value matters (levels, frames).
  public func subscribe(
    buffering policy: AsyncStream<Element>.Continuation.BufferingPolicy = .unbounded
  ) -> AsyncStream<Element> {
    let (stream, continuation) = AsyncStream.makeStream(
      of: Element.self, bufferingPolicy: policy)
    let id: Int? = state.withLock { state in
      guard !state.isFinished else { return nil }
      let id = state.nextID
      state.nextID += 1
      state.subscribers[id] = continuation
      return id
    }
    guard let id else {
      continuation.finish()
      return stream
    }
    continuation.onTermination = { [weak self] _ in
      self?.remove(id)
    }
    return stream
  }

  public func send(_ element: Element) {
    let subscribers = state.withLock { Array($0.subscribers.values) }
    for subscriber in subscribers { subscriber.yield(element) }
  }

  /// Ends every stream. Later subscriptions end immediately.
  public func finish() {
    let subscribers = state.withLock { state in
      state.isFinished = true
      let current = Array(state.subscribers.values)
      state.subscribers.removeAll()
      return current
    }
    for subscriber in subscribers { subscriber.finish() }
  }

  public var subscriberCount: Int { state.withLock { $0.subscribers.count } }

  private func remove(_ id: Int) {
    _ = state.withLock { $0.subscribers.removeValue(forKey: id) }
  }
}
