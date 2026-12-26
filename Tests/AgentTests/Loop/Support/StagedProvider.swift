import Foundation
import WingsuitCore
import WingsuitMocks

/// A model whose replies the test writes by hand, one event at a time.
final class StagedProvider: ModelProvider {
  final class Reply: Sendable {
    let request: ModelRequest
    let isCancelled = Locked(false)
    private let stream: AsyncThrowingStream<ModelStreamEvent, any Error>.Continuation
    private let calls = Locked<[ToolCall]>([])
    private let number: Int

    init(
      _ request: ModelRequest, number: Int,
      _ stream: AsyncThrowingStream<ModelStreamEvent, any Error>.Continuation
    ) {
      self.request = request
      self.number = number
      self.stream = stream
      stream.onTermination = { [isCancelled] reason in
        if case .cancelled = reason { isCancelled.value = true }
      }
      stream.yield(.started(model: "staged"))
    }

    @discardableResult
    func call(_ action: AgentAction, id: String? = nil, toolset: String? = nil) -> ToolCall {
      let call = calls.update { calls in
        let id = id ?? "r\(number)c\(calls.count + 1)"
        let call =
          toolset.map {
            ToolCall(
              id: id, toolset: $0, name: action.toolName,
              inputText: ToolCodec.encodeInput(action).jsonString)
          } ?? ToolCall(id: id, action: action)
        calls.append(call)
        return call
      }
      stream.yield(.toolCall(call))
      return call
    }

    /// A small model presses something by a name that isn't on the screen.
    func press(missing name: String) {
      let call = calls.update { calls in
        var call = ToolCall(
          id: "r\(number)c\(calls.count + 1)", toolset: nil, name: "ax_press", inputText: "{}")
        call.action = .failure(.notOnScreen(name: name))
        calls.append(call)
        return call
      }
      stream.yield(.toolCall(call))
    }

    func send(_ event: ModelStreamEvent) { stream.yield(event) }

    func finish(
      text: String = "", stopReason: StopReason? = nil,
      usage: TokenUsage = TokenUsage(input: 100, output: 20)
    ) {
      let calls = calls.value
      stream.yield(.usage(usage))
      stream.yield(
        .finished(
          AssistantTurn(
            providerID: "staged", model: "staged", rawContent: Data("[]".utf8), text: text,
            toolCalls: calls, stopReason: stopReason ?? (calls.isEmpty ? .endTurn : .toolUse))))
      stream.finish()
    }

    func fail(_ error: ProviderError) { stream.finish(throwing: error) }
  }

  let descriptor: ProviderDescriptor
  /// What it was given to read before anybody asked.
  let ahead = Locked<[ModelRequest]>([])
  let requests = Locked<[ModelRequest]>([])
  let advice = Locked(CompactionAdvice.unnecessary)
  let compactions = Locked(0)
  private let replies: AsyncStream<Reply>
  private let source: AsyncStream<Reply>.Continuation

  init(engine: EngineKind = .claude) {
    (replies, source) = AsyncStream.makeStream(of: Reply.self)
    descriptor = ProviderDescriptor(
      id: "staged", engine: engine, displayName: "Staged", supportsKeyframes: true,
      isMetered: engine != .local)
  }

  func readAhead(_ request: ModelRequest) async throws -> UsageEvent? {
    ahead.update { $0.append(request) }
    return nil
  }

  func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelStreamEvent, any Error> {
    let number = requests.update {
      $0.append(request); return $0.count
    }
    let (stream, continuation) = AsyncThrowingStream.makeStream(
      of: ModelStreamEvent.self, throwing: (any Error).self)
    source.yield(Reply(request, number: number, continuation))
    return stream
  }

  /// The reply to the next request, as soon as there is one.
  func next() async -> Reply {
    for await reply in replies { return reply }
    preconditionFailure("the provider is gone")
  }

  func warmUp() async throws {}
  func availableModels() async throws -> [ModelInfo] {
    [
      ModelInfo(id: "staged", displayName: "Staged"),
      ModelInfo(id: "claude-sonnet-5-6", displayName: "Claude Sonnet 5.6"),
    ]
  }
  func model(for speed: ModelSpeed, override: String?) async -> String { override ?? "staged" }
  func cost(of usage: TokenUsage, model: String) -> Double { Double(usage.output) / 1000 }
  func compactionAdvice(
    for conversation: Conversation, lastUsage: TokenUsage?
  ) -> CompactionAdvice { advice.value }

  func compact(_ request: ModelRequest) async throws -> (Conversation, TokenUsage) {
    compactions.update { $0 += 1 }
    advice.value = .unnecessary
    var conversation = request.conversation
    conversation.compact(
      first: max(0, conversation.items.count - 2),
      into: CompactedHistory(providerID: "staged", rawContent: Data("[]".utf8), summary: "S"))
    return (conversation, TokenUsage(input: 1000, output: 200))
  }
}

/// What the API demands of every conversation it's sent.
enum ConversationRules {
  /// Problems with one request. Empty when it's valid.
  static func problems(in conversation: Conversation) -> [String] {
    var problems: [String] = []
    var open: [String] = []
    var previousWasUser = false
    for (index, item) in conversation.items.enumerated() {
      switch item {
      case .compacted:
        if index != 0 { problems.append("a summary at \(index), not at the start") }
        previousWasUser = false
      case .assistant(let turn):
        if !open.isEmpty { problems.append("calls \(open) were never answered") }
        open = turn.toolCalls.map(\.id)
        if Set(open).count != open.count { problems.append("repeated call IDs in turn \(index)") }
        previousWasUser = false
      case .user(let turn):
        let answered = turn.results.map(\.callID)
        // After a summary the calls it swallowed can't be seen any more.
        let isAfterSummary = index == 1 && conversation.items.first?.isSummary == true
        if answered != open, !isAfterSummary {
          problems.append("turn \(index) answers \(answered) instead of \(open)")
        }
        open = []
        if previousWasUser, !answered.isEmpty { problems.append("results without calls") }
        previousWasUser = true
        for result in turn.results where result.result.isError && result.result.hasImage {
          problems.append("an error result with a picture")
        }
      }
    }
    if !open.isEmpty { problems.append("the request ends with open calls \(open)") }
    return problems
  }

  /// Whether `later` only adds to `earlier`, apart from the last user turn, which may be retried.
  static func isExtension(_ later: Conversation, of earlier: Conversation) -> Bool {
    if later.items.first?.isSummary == true, earlier.items.first?.isSummary != true { return true }
    let kept = earlier.items.dropLast()
    return later.items.count >= kept.count && Array(later.items.prefix(kept.count)) == Array(kept)
  }
}

extension ConversationItem {
  var isSummary: Bool { if case .compacted = self { true } else { false } }
}

extension ModelRequest {
  var lastUserTurn: UserTurn? {
    if case .user(let turn)? = conversation.items.last { return turn }
    return nil
  }

  var context: String {
    (lastUserTurn?.content ?? []).compactMap {
      if case .context(let text) = $0 { text } else { nil }
    }.joined(separator: "\n")
  }

  var instructions: [String] {
    (lastUserTurn?.content ?? []).compactMap {
      if case .instruction(let text) = $0 { text } else { nil }
    }
  }

  var pictures: [EncodedImage] {
    (lastUserTurn?.results.flatMap(\.result.content) ?? []).compactMap {
      if case .image(let image) = $0 { image } else { nil }
    }
      + (lastUserTurn?.content ?? []).compactMap {
        if case .image(let image, _) = $0 { image } else { nil }
      }
  }
}
