import Observation
import WingsuitCore

@MainActor
@Observable
final class TryItModel {
  enum State: Equatable {
    case ready
    case running(status: String)
    case waiting(String)
    case finished
    case stopped
    case failed(String)
  }

  private(set) var state = State.ready

  @ObservationIgnored private let run: @MainActor () -> AsyncStream<TryItEvent>
  @ObservationIgnored private var work: Task<Void, Never>?

  init(run: @escaping @MainActor () -> AsyncStream<TryItEvent>) { self.run = run }

  isolated deinit { work?.cancel() }

  var isRunning: Bool {
    switch state {
    case .running, .waiting: true
    default: false
    }
  }

  func start() {
    guard !isRunning else { return }
    state = .running(status: "Starting")
    let events = run()
    work = Task { [weak self] in
      for await event in events {
        guard !Task.isCancelled, let self else { return }
        self.state = Self.state(after: event)
      }
      guard !Task.isCancelled, let self, self.isRunning else { return }
      self.state = .failed("The task ended early. Try it again.")
    }
  }

  /// Stops the task, not just the display of it: the stream ends, and with it the task.
  func stop() {
    guard isRunning else { return }
    work?.cancel()
    work = nil
    state = .stopped
  }

  private static func state(after event: TryItEvent) -> State {
    switch event {
    case .status(let text): .running(status: text)
    case .waiting(let text): .waiting(text)
    case .finished: .finished
    case .stopped: .stopped
    case .failed(let reason): .failed(reason)
    }
  }
}
