import WingsuitCore

/// Why the calls left in a reply won't run.
enum BatchEnd: Sendable, Hashable {
  /// A call failed, was refused or was declined.
  case failure
  case surprise(UnexpectedChange)
  case takeover
  case pause
  case stop
  /// The user corrected the plan, so the rest of it is void.
  case correction
  /// A question went to the user. What follows was planned without the answer.
  case question
  case finished
}

enum TaskEnding: Sendable, Hashable {
  case finished(summary: String)
  case stopped(StopCause)
  case failed(String)

  var state: TaskState {
    switch self {
    case .finished(let summary): .finished(summary: summary)
    case .stopped(let cause): .stopped(cause)
    case .failed(let message): .failed(message)
    }
  }
}

/// What one task is doing and what it may do next.
///
/// Pure rules: no clock, screen, model or threads. `TaskRunner` tells it what happened and carries
/// out the effects it returns, so every transition can be tested by itself.
struct TaskMachine: Sendable {
  enum Step: Sendable, Hashable {
    /// Nothing is under way: before the first turn, between two turns, while paused, at the end.
    case idle
    /// The next request is being put together. That includes waiting for the screen to settle.
    case assembling
    /// A request is out and its calls run as they arrive.
    case exchanging
  }

  /// What the running call is waiting for.
  enum CallPhase: Sendable, Hashable {
    case acting
    /// Another task has the mouse and keyboard.
    case queued
    case reviewing(ReviewRequest)
  }

  /// One request, its reply and the calls in it.
  struct Exchange: Sendable {
    enum Reply: Sendable {
      case streaming
      case complete(AssistantTurn)
      case broken(ProviderError)
      /// Wingsuit stopped reading.
      case cut
    }

    var attempt: Int
    var ledger = CallLedger()
    var reply = Reply.streaming
    var end: BatchEnd?
    var runningID: String?

    var isStreaming: Bool { if case .streaming = reply { true } else { false } }
    var isOver: Bool { !isStreaming && runningID == nil && ledger.isComplete }
  }

  enum Effect: Sendable {
    /// Put the next request together and send it.
    case assemble(attempt: Int)
    case cancelAssembly
    case run(ToolCall)
    /// Answered without running it.
    case skipped(ToolCall)
    /// End the running call now.
    case interruptCall
    /// Stop reading the reply now.
    case cancelReply
    /// Nothing came of the request yet. Take it back, with everything it carried.
    case dropRequest
    /// Let the reply end by itself for a moment, then cut it off.
    case drainReply
    /// The exchange is over. Store it before going on.
    case commit(Exchange)
  }

  private(set) var step = Step.idle
  private(set) var exchange: Exchange?
  private(set) var callPhase = CallPhase.acting
  /// Everything that keeps the task from going on, oldest first. It runs again when all are gone.
  private(set) var holds: [PauseReason] = []
  private(set) var ending: TaskEnding?
  private var attempt = 0

  var isEnded: Bool { ending != nil }
  var isRunning: Bool { ending == nil && holds.isEmpty }
  var isReviewing: Bool { if case .reviewing = callPhase { true } else { false } }
  var isStreaming: Bool { exchange?.isStreaming ?? false }

  var state: TaskState {
    if let ending { return ending.state }
    if let reason = holds.max(by: { $0.weight < $1.weight }) { return .paused(reason) }
    switch callPhase {
    case .queued: return .queued
    case .reviewing(let request): return .needsReview(request)
    case .acting: return exchange?.runningID == nil ? .thinking : .acting
    }
  }

  /// Whether work done for `attempt` still counts.
  func isCurrent(_ attempt: Int) -> Bool { isRunning && attempt == self.attempt }

  // MARK: Turns

  /// Starts on the next request. Does nothing unless the task is free to go on.
  mutating func proceed() -> [Effect] {
    guard isRunning, step == .idle else { return [] }
    attempt += 1
    step = .assembling
    return [.assemble(attempt: attempt)]
  }

  /// The request goes out now. False when it has been overtaken and mustn't.
  mutating func send(attempt: Int) -> Bool {
    guard isCurrent(attempt), step == .assembling else { return false }
    step = .exchanging
    exchange = Exchange(attempt: attempt)
    callPhase = .acting
    return true
  }

  /// The request can't be put together. The caller says why with `hold` or `end`.
  mutating func giveUpAssembly(attempt: Int) {
    guard step == .assembling, attempt == self.attempt else { return }
    step = .idle
  }

  mutating func received(_ call: ToolCall, attempt: Int) -> [Effect] {
    guard let current = exchange, current.attempt == attempt, current.isStreaming,
      exchange?.ledger.add(call) == true
    else { return [] }
    guard current.end == nil else {
      exchange?.ledger.answer(call.id, with: .notExecuted)
      return [.skipped(call)]
    }
    return runNext()
  }

  /// `id` is the running call, or nil while the next request waits for the input lock.
  mutating func setCallPhase(_ phase: CallPhase, of id: String?) {
    guard exchange?.runningID == id else { return }
    callPhase = phase
  }

  /// The running call is over. An error ends the batch, and so does `end`.
  mutating func completed(
    _ id: String, with result: ActionResult, ending end: BatchEnd? = nil
  ) -> [Effect] {
    guard exchange?.runningID == id else { return [] }
    exchange?.ledger.answer(id, with: result)
    exchange?.runningID = nil
    callPhase = .acting
    if let cause = end ?? (result.isError ? .failure : nil) { return endBatch(cause) }
    return runNext() + finishIfOver()
  }

  mutating func replyCompleted(_ turn: AssistantTurn, attempt: Int) -> [Effect] {
    guard exchange?.attempt == attempt, isStreaming else { return [] }
    var effects: [Effect] = []
    // Some providers name their calls only at the end.
    for call in turn.toolCalls { effects += received(call, attempt: attempt) }
    exchange?.reply = .complete(turn)
    return effects + finishIfOver()
  }

  /// The stream failed. Calls that were delivered still count: some of them have run. False means
  /// there were none, and the request may be sent again as if nothing had happened.
  mutating func replyBroke(_ error: ProviderError, attempt: Int) -> (wasUsed: Bool, [Effect]) {
    guard let current = exchange, current.attempt == attempt, current.isStreaming else {
      return (true, [])
    }
    if current.ledger.isEmpty {
      exchange = nil
      step = .idle
      return (false, [])
    }
    exchange?.reply = .broken(error)
    return (true, finishIfOver())
  }

  /// Wingsuit stopped reading the reply.
  mutating func replyCut(attempt: Int) -> [Effect] {
    guard exchange?.attempt == attempt, isStreaming else { return [] }
    exchange?.reply = .cut
    return finishIfOver()
  }

  // MARK: Interruptions

  /// Something made the rest of the reply worthless, but the task goes on.
  mutating func interrupt(_ cause: BatchEnd) -> [Effect] {
    guard isRunning else { return [] }
    return endExchange(cause)
  }

  mutating func hold(_ reason: PauseReason) -> [Effect] {
    guard ending == nil else { return [] }
    let wasRunning = holds.isEmpty
    holds.removeAll { $0.weight == reason.weight }
    holds.append(reason)
    guard wasRunning else { return [] }
    switch step {
    case .idle: return []
    case .assembling:
      step = .idle
      return [.cancelAssembly]
    case .exchanging: return endExchange(reason == .userTookOver ? .takeover : .pause)
    }
  }

  /// Takes away the holds that match. When none is left, the caller goes on with `proceed`.
  mutating func lift(_ isLifted: (PauseReason) -> Bool) -> [Effect] {
    guard ending == nil, !holds.isEmpty else { return [] }
    holds.removeAll(where: isLifted)
    guard holds.isEmpty, isStreaming, let attempt = exchange?.attempt else { return [] }
    return [.cancelReply] + replyCut(attempt: attempt)
  }

  mutating func end(_ ending: TaskEnding) -> [Effect] {
    guard self.ending == nil else { return [] }
    self.ending = ending
    holds.removeAll()
    switch step {
    case .idle: return []
    case .assembling:
      step = .idle
      return [.cancelAssembly]
    case .exchanging:
      if case .finished = ending { return endExchange(.finished) }
      let wasStreaming = isStreaming
      exchange?.reply = .cut
      return (wasStreaming ? [.cancelReply] : []) + endBatch(.stop)
    }
  }

  // MARK: Rules

  private mutating func endExchange(_ cause: BatchEnd) -> [Effect] {
    guard let current = exchange else { return [] }
    if current.ledger.isEmpty, current.isStreaming, cause != .finished {
      // Nothing was asked for yet, so the request can be forgotten and sent again with news.
      exchange = nil
      step = .idle
      return [.dropRequest]
    }
    return endBatch(cause)
  }

  private mutating func endBatch(_ cause: BatchEnd) -> [Effect] {
    guard let current = exchange else { return [] }
    guard current.end == nil else {
      return (cause == .stop && current.runningID != nil ? [.interruptCall] : []) + finishIfOver()
    }
    exchange?.end = cause
    let skipped = exchange?.ledger.skipRest(except: current.runningID) ?? []
    var effects = skipped.map { Effect.skipped($0) }
    if current.runningID != nil { effects.append(.interruptCall) }
    if current.isStreaming { effects.append(.drainReply) }
    return effects + finishIfOver()
  }

  private mutating func runNext() -> [Effect] {
    guard isRunning, let current = exchange, current.end == nil, current.runningID == nil,
      let next = current.ledger.nextUnanswered
    else { return [] }
    exchange?.runningID = next.id
    callPhase = .acting
    return [.run(next)]
  }

  private mutating func finishIfOver() -> [Effect] {
    guard let current = exchange, current.isOver else { return [] }
    exchange = nil
    step = .idle
    return [.commit(current)]
  }
}

extension PauseReason {
  /// Which reason the user sees when there are several: the one that takes the most to resolve.
  /// Unique per case, so it also tells the kinds apart.
  var weight: Int {
    switch self {
    case .missingPermission: 6
    case .budget: 5
    case .waitingForAnswer: 4
    case .userMustAct: 3
    case .connection: 2
    case .userPaused: 1
    case .userTookOver: 0
    case .listening: -1
    }
  }
}
