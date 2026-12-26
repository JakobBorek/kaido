import Foundation
import Synchronization
import WingsuitCore

/// One scripted reply.
public struct MockTurn: Sendable {
  public var progress: String?
  public var text: String
  public var actions: [AgentAction]
  /// Before the first event, then between tool calls.
  public var firstDelay: Duration
  public var delayBetweenCalls: Duration
  public var stopReason: StopReason?
  public var usage: TokenUsage
  /// Breaks the stream off with this error after the given number of tool calls.
  public var failure: (afterCalls: Int, error: ProviderError)?

  public init(
    text: String = "", actions: [AgentAction] = [], progress: String? = nil,
    firstDelay: Duration = .zero, delayBetweenCalls: Duration = .zero,
    stopReason: StopReason? = nil, usage: TokenUsage = TokenUsage(input: 100, output: 20),
    failure: (afterCalls: Int, error: ProviderError)? = nil
  ) {
    self.text = text
    self.actions = actions
    self.progress = progress
    self.firstDelay = firstDelay
    self.delayBetweenCalls = delayBetweenCalls
    self.stopReason = stopReason
    self.usage = usage
    self.failure = failure
  }

  public static func done(_ summary: String = "Done") -> MockTurn {
    MockTurn(actions: [.taskDone(summary: summary)])
  }
}

/// A model that follows a script, or answers through a closure that sees each request.
public final class MockProvider: ModelProvider {
  public let descriptor: ProviderDescriptor
  public let requests = Locked<[ModelRequest]>([])
  public let advice = Locked<CompactionAdvice>(.unnecessary)
  public let compactions = Locked(0)
  public let summaries = Locked<[(before: Conversation, after: Conversation)]>([])
  private let script: Locked<[MockTurn]>
  private let respond: (@Sendable (ModelRequest) -> MockTurn)?
  private let callCounter = Locked(0)

  /// Replies with each turn in order, then with `task_done`.
  public init(_ script: [MockTurn] = [], engine: EngineKind = .claude, isMetered: Bool = true) {
    self.script = Locked(script)
    respond = nil
    descriptor = ProviderDescriptor(
      id: "mock", engine: engine, displayName: "Mock", supportsKeyframes: true,
      isMetered: isMetered)
  }

  public init(respond: @escaping @Sendable (ModelRequest) -> MockTurn) {
    script = Locked([])
    self.respond = respond
    descriptor = ProviderDescriptor(
      id: "mock", engine: .claude, displayName: "Mock", supportsKeyframes: true, isMetered: true)
  }

  public func warmUp() async throws {}

  public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelStreamEvent, any Error> {
    requests.update { $0.append(request) }
    let turn =
      respond?(request) ?? script.update { $0.isEmpty ? .done() : $0.removeFirst() }
    return AsyncThrowingStream { continuation in
      let task = Task { [callCounter] in
        do {
          if turn.firstDelay > .zero { try await Task.sleep(for: turn.firstDelay) }
          continuation.yield(.started(model: "mock-model"))
          if let progress = turn.progress { continuation.yield(.progress(progress)) }
          if !turn.text.isEmpty { continuation.yield(.text(turn.text)) }
          var calls: [ToolCall] = []
          for action in turn.actions {
            if let failure = turn.failure, failure.afterCalls == calls.count { throw failure.error }
            if turn.delayBetweenCalls > .zero {
              try await Task.sleep(for: turn.delayBetweenCalls)
            }
            try Task.checkCancellation()
            let call = ToolCall(
              id: "call_\(callCounter.update { $0 += 1; return $0 })", action: action)
            continuation.yield(.toolCallStarted(id: call.id, name: call.name))
            continuation.yield(.toolCall(call))
            calls.append(call)
          }
          if let failure = turn.failure { throw failure.error }
          continuation.yield(.usage(turn.usage))
          continuation.yield(
            .finished(
              AssistantTurn(
                providerID: "mock", model: "mock-model", rawContent: Data("[]".utf8),
                text: turn.text, toolCalls: calls,
                stopReason: turn.stopReason ?? (calls.isEmpty ? .endTurn : .toolUse))))
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  public func availableModels() async throws -> [ModelInfo] {
    [ModelInfo(id: "mock-model", displayName: "Mock Model")]
  }

  public func model(for speed: ModelSpeed, override: String?) async -> String {
    override ?? "mock-model"
  }

  public func cost(of usage: TokenUsage, model: String) -> Double {
    guard descriptor.isMetered else { return 0 }
    return ModelPrice(input: 4, output: 20, cacheRead: 0.2, cacheWrite5m: 5, cacheWrite1h: 8)
      .cost(of: usage)
  }

  public func compactionAdvice(
    for conversation: Conversation, lastUsage: TokenUsage?
  ) -> CompactionAdvice { advice.value }

  public func compact(_ request: ModelRequest) async throws -> (Conversation, TokenUsage) {
    compactions.update { $0 += 1 }
    advice.value = .unnecessary
    var conversation = request.conversation
    // Keep the newest exchange, as the API does.
    let count = max(0, conversation.items.count - 2)
    conversation.compact(
      first: count,
      into: CompactedHistory(providerID: "mock", rawContent: Data("[]".utf8), summary: "Summary"))
    summaries.update { $0.append((request.conversation, conversation)) }
    return (conversation, TokenUsage(input: 1000, output: 200))
  }
}

/// Decides reviews for tests. It approves only through `ReviewSession`, after the real three
/// seconds, unless the session was made with a test clock.
public final class MockReviewer: ReviewPresenting {
  /// `lock`: the card closes because the Mac is locked or everything is stopped.
  public enum Answer: Sendable { case approve, cancel, ignore, lock }
  public let answer: Locked<Answer>
  public let onLock = Locked<@Sendable () -> Void>({})
  public let presented = Locked<[ReviewRequest]>([])

  public init(_ answer: Answer = .cancel) { self.answer = Locked(answer) }

  public func present(_ session: ReviewSession) async -> ReviewOutcome {
    presented.update { $0.append(session.request) }
    switch answer.value {
    case .cancel: session.cancel(.cancelButton)
    case .lock:
      onLock.value()
      session.cancel(.taskStopped)
    case .approve:
      try? await Task.sleep(for: session.remainingWait)
      while !session.canApprove, session.outcomeIfResolved == nil {
        try? await Task.sleep(for: .milliseconds(5))
      }
      try? session.approve(via: .approveButton)
    case .ignore: break
    }
    return await session.outcome()
  }
}

/// Allows everything unless a rule closure says otherwise.
public final class MockSafety: SafetyChecking {
  public let evaluated = Locked<[ProposedAction]>([])
  public let findings = Locked<[InjectionFinding]>([])
  private let rule: @Sendable (ProposedAction, ReviewDeclaration?) -> SafetyVerdict

  public init(
    rule: @escaping @Sendable (ProposedAction, ReviewDeclaration?) -> SafetyVerdict = { _, _ in
      .allow
    }
  ) { self.rule = rule }

  public func evaluate(
    _ action: ProposedAction, declared: ReviewDeclaration?
  ) -> SafetyVerdict {
    evaluated.update { $0.append(action) }
    return rule(action, declared)
  }

  public func scanForInjection(_ texts: [String], task: String) -> [InjectionFinding] {
    findings.value
  }

  public func containsSecret(_ text: String) -> SecretKind? {
    text.lowercased().contains("secret") ? .password : nil
  }
}

public final class MockUsageTracker: UsageTracking {
  public let recorded = Locked<[UsageEvent]>([])
  /// Consumed one per check.
  public let notices = Locked<[BudgetNotice]>([])
  public init() {}
  public func record(_ event: UsageEvent) async { recorded.update { $0.append(event) } }
  public func snapshot() async -> UsageSnapshot {
    let total = recorded.value.reduce(0) { $0 + $1.costUSD }
    return UsageSnapshot(sessionUSD: total, todayUSD: total, weekUSD: total)
  }
  public func checkBudget() async -> BudgetNotice? {
    notices.update { $0.isEmpty ? nil : $0.removeFirst() }
  }
}

public final class MockActionLog: ActionLogging {
  public let entries = Locked<[ActionLogEntry]>([])
  public let images = Locked(0)
  public init() {}
  public func log(_ entry: ActionLogEntry) { entries.update { $0.append(entry) } }
  public func attach(_ image: EncodedImage, task: String) { images.update { $0 += 1 } }
  public func rotate() async {}
  public func flush() async {}
}

/// Runs a closure in place of a real tool.
public final class MockTool: AgentTool {
  public let definition: ToolDefinition
  public let runs = Locked<[AgentAction]>([])
  /// What it answers instead of what it was made with.
  public let result = Locked<ActionResult?>(nil)
  private let body: @Sendable (AgentAction, ToolContext) async -> ActionResult

  public init(
    _ definition: ToolDefinition,
    body: @escaping @Sendable (AgentAction, ToolContext) async -> ActionResult = { _, _ in .ok }
  ) {
    self.definition = definition
    self.body = body
  }

  public func run(_ action: AgentAction, context: ToolContext) async -> ActionResult {
    runs.update { $0.append(action) }
    if let result = result.value { return result }
    return await body(action, context)
  }
}

/// Records what the interface asks for and lets tests publish what the agent would say.
public final class MockAgentController: AgentControlling {
  public enum Call: Sendable, Hashable {
    case submit(TaskRequest)
    case extend(TaskID, String, isDetailOnly: Bool)
    case closeInput(TaskID)
    case pause(TaskID, PauseReason)
    case resume(TaskID?)
    case stop(TaskID?, StopCause)
    case answer(TaskID, String)
    case focus(TaskID)
    case budget(continuing: Bool)
  }

  public let calls = Locked<[Call]>([])
  public let snapshots = Locked<[TaskSnapshot]>([])
  public let events: AgentEventBus

  public init(events: AgentEventBus = AgentEventBus()) { self.events = events }

  public func submit(_ request: TaskRequest) async -> TaskID {
    calls.update { $0.append(.submit(request)) }
    if case .redirect(let id) = request.placement { return id }
    let snapshot = TaskSnapshot(
      title: request.text.split(separator: " ").prefix(3).joined(separator: " "),
      request: request.text)
    snapshots.update { $0.append(snapshot) }
    events.send(.taskAdded(snapshot))
    return snapshot.id
  }

  public func extend(_ task: TaskID, with text: String, isDetailOnly: Bool) async {
    calls.update { $0.append(.extend(task, text, isDetailOnly: isDetailOnly)) }
  }

  public func closeInput(of task: TaskID) async { calls.update { $0.append(.closeInput(task)) } }

  public func pause(_ task: TaskID, reason: PauseReason) async {
    calls.update { $0.append(.pause(task, reason)) }
    events.send(.paused(task, reason))
  }

  public func resume(_ task: TaskID?) async {
    calls.update { $0.append(.resume(task)) }
    if let task { events.send(.resumed(task)) }
  }

  public func stop(_ task: TaskID?, cause: StopCause) async {
    calls.update { $0.append(.stop(task, cause)) }
  }

  public func answer(_ task: TaskID, with text: String) async {
    calls.update { $0.append(.answer(task, text)) }
  }

  public func focus(_ task: TaskID) async { calls.update { $0.append(.focus(task)) } }

  public func resolveBudgetPause(continuing: Bool) async {
    calls.update { $0.append(.budget(continuing: continuing)) }
  }

  public func tasks() async -> [TaskSnapshot] { snapshots.value }

  public func transcript(of task: TaskID) async -> ChatTranscript? {
    snapshots.value.first { $0.id == task }.map {
      ChatTranscript(title: $0.title, messages: [.init(role: .user, text: $0.request)])
    }
  }
}

/// Hands the lock to everyone in turn.
public final class MockInputLock: InputLocking {
  private let current = Locked<TaskID?>(nil)
  public init() {}
  public var holder: TaskID? { current.value }

  public func acquire(for task: TaskID) async throws {
    while true {
      let isMine = current.update { holder in
        if holder == nil { holder = task }
        return holder == task
      }
      if isMine { return }
      try await Task.sleep(for: .milliseconds(1))
    }
  }

  public func release(by task: TaskID) async {
    current.update { if $0 == task { $0 = nil } }
  }
}
