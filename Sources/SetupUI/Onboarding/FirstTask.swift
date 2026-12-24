import WingsuitCore

/// How the "Try it" task is going.
public enum TryItEvent: Sendable, Hashable {
  /// What Wingsuit is doing now, e.g. `Opening Calculator`.
  case status(String)
  /// It waits for the user. The text says for what.
  case waiting(String)
  case finished
  /// The user stopped it.
  case stopped
  case failed(String)
}

/// The guided first task.
public enum FirstTask {
  public static let request = "Open Calculator and add 2 and 2"

  /// Runs it with the real agent. The stream ends with the task. Dropping the stream stops the task.
  public static func run(
    agent: any AgentControlling, events: AgentEventBus
  ) -> AsyncStream<TryItEvent> {
    // Subscribed before the task exists, so its first events aren't missed.
    let feed = events.subscribe()
    return AsyncStream { continuation in
      let work = Task {
        let id = await agent.submit(
          TaskRequest(text: request, origin: .onboarding, placement: .newTask))
        for await event in feed {
          guard case .taskChanged(let task) = event, task.id == id,
            let next = TryItEvent(task)
          else { continue }
          continuation.yield(next)
          if task.state.isTerminal { break }
        }
        if Task.isCancelled { await agent.stop(id, cause: .stopButton) }
        continuation.finish()
      }
      continuation.onTermination = { reason in
        if case .cancelled = reason { work.cancel() }
      }
    }
  }
}

extension TryItEvent {
  init?(_ task: TaskSnapshot) {
    switch task.state {
    case .finished: self = .finished
    case .stopped: self = .stopped
    case .failed(let reason): self = .failed(reason)
    case .needsReview:
      self = .waiting("\(AppIdentity.name) asks before it goes on. Look at the card.")
    case .paused(let reason): self = .waiting(Self.explain(reason))
    case .queued, .thinking, .acting:
      guard !task.statusLine.isEmpty else { return nil }
      self = .status(task.statusLine)
    }
  }

  private static func explain(_ reason: PauseReason) -> String {
    switch reason {
    case .listening: "Listening."
    case .userTookOver:
      "You moved the mouse or typed, so \(AppIdentity.name) paused. Press Continue in the bar."
    case .userPaused: "Paused. Press Continue in the bar."
    case .budget: "Half of this week’s budget is used. Answer the question in the bar."
    case .waitingForAnswer(let question): question
    case .missingPermission(let kind): "\(kind.title) is off."
    case .userMustAct(let what): what
    case .connection: "The connection broke off. Press Continue in the bar to try again."
    }
  }
}
