import Foundation
import Synchronization
import WingsuitCore

/// Claude over the Messages API, with the user's own key.
///
/// It turns a `Conversation` into requests that only ever grow, so the prompt cache holds and the
/// model keeps its earlier thinking, and it hands out every tool call the moment it's complete.
public final class ClaudeModelProvider: ModelProvider {
  /// Marks the turns and summaries only this provider can send back.
  static let providerID = "claude"

  /// The instructions Wingsuit gives Claude for tasks. A `SystemPrompt` with an empty `base` gets them
  /// automatically, or the ones for plain conversation when the request has no computer tools.
  public static let agentPrompt = Prompts.agent

  public let descriptor = ProviderDescriptor(
    id: ClaudeModelProvider.providerID, engine: .claude, displayName: "Claude",
    supportsKeyframes: true, isMetered: true)

  private let transport: any WireTransport
  private let catalog: any ModelCatalog
  private let builder: RequestBuilder
  private let retries: ReplyRetries
  private let showsUpdates: Bool
  /// Conversations whose earlier thinking the API refused. From then on it drops what doesn't match.
  private let mended = Mutex<Set<TaskID>>([])
  /// When each model last read the instructions and tools, by what they were.
  private let readings = Mutex<[Reading: Date]>([:])
  private let readingNow = Mutex<[Reading: Task<UsageEvent?, any Error>]>([:])

  private struct Reading: Hashable {
    var model: String
    var system: [String]
    var tools: [ToolDefinition]
  }
  /// They're kept for an hour after each use.
  private static let freshness: TimeInterval = 55 * 60

  /// `settings` is there for what the user may one day choose about the provider itself. Speed, model
  /// and instructions come with each request, so a change in Settings never touches a running task.
  public convenience init(secrets: any SecretStoring, settings: any SettingsStoring) {
    let transport = HTTPTransport(secrets: secrets)
    self.init(
      transport: transport, catalog: AnthropicModelCatalog(transport: transport, secrets: secrets))
  }

  /// - Parameter showsUpdates: Sends the model's short progress notes as `.progress`. Off by default:
  ///   they cost output tokens, and the bench has to show that they help the status line first.
  init(
    transport: any WireTransport, catalog: any ModelCatalog,
    builder: RequestBuilder = RequestBuilder(), retries: ReplyRetries = ReplyRetries(),
    showsUpdates: Bool = false
  ) {
    self.transport = transport
    self.catalog = catalog
    self.builder = builder
    self.retries = retries
    self.showsUpdates = showsUpdates
  }

  // MARK: Models and prices

  public func warmUp() async throws { try await transport.warmUp() }

  /// With `max_tokens` 0 the model reads everything up to the cache markers, writes nothing, and only the
  /// reading is paid for. The first real request would have paid for it anyway.
  public func readAhead(_ request: ModelRequest) async throws -> UsageEvent? {
    let options = await options(for: request)
    let reading = Reading(
      model: options.model, system: Prompts.system(for: request), tools: request.tools)
    let isFresh = readings.withLock {
      ($0[reading]?.timeIntervalSinceNow ?? -.infinity) > -Self.freshness
    }
    guard !isFresh else { return nil }
    let (work, isMine) = readingNow.withLock { running -> (Task<UsageEvent?, any Error>, Bool) in
      if let task = running[reading] { return (task, false) }
      let task = Task { try await self.read(request, options, reading) }
      running[reading] = task
      return (task, true)
    }
    guard isMine else {
      _ = try? await work.value
      return nil
    }
    defer { readingNow.withLock { $0[reading] = nil } }
    return try await work.value
  }

  private func read(
    _ request: ModelRequest, _ options: RequestOptions, _ reading: Reading
  ) async throws -> UsageEvent? {
    var options = options
    options.maxTokens = 0
    var request = request
    var placeholder = Conversation()
    placeholder.append(UserTurn(content: [.instruction("Hi")]))
    request.conversation = placeholder
    let answer = try await transport.send(builder.build(request, options: options))
    var meter = UsageMeter()
    meter.add(answer["usage"])
    let usage = meter.usage
    guard usage.cacheRead + usage.cacheWrite1h + usage.cacheWrite5m > 0 else { return nil }
    readings.withLock { $0[reading] = Date() }
    Log.provider.notice(
      "read ahead: \(usage.cacheWrite1h) tokens written, \(usage.cacheRead) known already")
    return UsageEvent(
      taskID: request.taskID, model: options.model, usage: usage,
      costUSD: cost(of: usage, model: options.model))
  }

  /// Waits for a reading that's under way: it's further along than a new one would be.
  private func finishReading(for request: ModelRequest, model: String) async {
    let reading = Reading(model: model, system: Prompts.system(for: request), tools: request.tools)
    if let work = readingNow.withLock({ $0[reading] }) {
      let limit = Task { try? await Task.sleep(for: .seconds(8)) }
      await withTaskGroup(of: Void.self) { group in
        group.addTask { _ = try? await work.value }
        group.addTask { await limit.value }
        await group.next()
        limit.cancel()
        group.cancelAll()
      }
    }
    readings.withLock { $0[reading] = Date() }
  }

  /// Models that can't operate a computer aren't listed: every task would fail on them.
  public func availableModels() async throws -> [ModelInfo] {
    try await catalog.availableModels().filter { ModelTraits($0.id).takesComputerToolset }
  }

  public func model(for speed: ModelSpeed, override: String?) async -> String {
    await catalog.model(for: speed, override: override)
  }

  public func cost(of usage: TokenUsage, model: String) -> Double {
    catalog.price(of: model).cost(of: usage) * PriceTable.share(of: usage, model: model)
  }

  // MARK: Replies

  /// Streams one reply.
  ///
  /// A reply that breaks off before its first tool call is asked for again, and `.started` comes a
  /// second time: whatever text arrived before it no longer counts. Every attempt that cost money
  /// sends one `.usage`; the last one belongs to the finished turn. After the first tool call nothing
  /// is repeated, and the stream ends with `.streamInterrupted`.
  public func stream(
    _ request: ModelRequest
  ) -> AsyncThrowingStream<ModelStreamEvent, any Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          let options = await options(for: request)
          await finishReading(for: request, model: options.model)
          _ = try await run(request, options: options, deliver: { continuation.yield($0) }) {
            // The reply is over before the connection is. Letting the rest arrive keeps it warm.
            continuation.finish()
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { reason in
        if case .cancelled = reason { task.cancel() }
      }
    }
  }

  private func options(for request: ModelRequest) async -> RequestOptions {
    let model = await catalog.model(for: request.speed, override: request.modelOverride)
    let speed = await catalog.speedOptions(for: request.speed, model: model)
    let isMended = mended.withLock { $0.contains(request.taskID) }
    var options = RequestOptions(
      model: model, body: speed.body, headers: speed.headers,
      dropsInvalidThinking: isMended || HistoryRecord.isPruned(request.conversation),
      showsUpdates: showsUpdates)
    // Whoever chose the quickest model wants quick steps. Once a task needs thought it keeps thinking:
    // the two don't mix within one conversation.
    options.skipsThinking =
      ModelTraits(model).canSkipThinking && request.effort == .low
      && !Self.holdsThinking(request.conversation)
    return options
  }

  private static let thinkingMark = Data(#""type":"thinking""#.utf8)

  private static func holdsThinking(_ conversation: Conversation) -> Bool {
    conversation.items.contains { item in
      guard case .assistant(let turn) = item else { return false }
      return turn.rawContent.range(of: thinkingMark) != nil
    }
  }

  /// Runs a request to its end and repeats it when that's safe and useful.
  private func run(
    _ request: ModelRequest, options: RequestOptions, deliver: (ModelStreamEvent) -> Void,
    onFinish: () -> Void = {}
  ) async throws -> ReplyAssembler {
    var options = options
    var failures = 0
    while true {
      try Task.checkCancellation()
      let wire = try builder.build(request, options: options)
      var reply = ReplyAssembler(model: options.model)
      var isReported = false
      func report() {
        guard !isReported else { return }
        isReported = true
        log(reply, of: request)
        deliver(.usage(reply.usage))
        deliver(.finished(reply.turn()))
        onFinish()
      }
      var failure: ProviderError?
      do {
        for try await event in transport.stream(wire) {
          for output in try reply.ingest(event) { deliver(output) }
          if reply.isFinished, !Self.isWorthRepeating(reply) || failures >= retries.limit {
            report()
          }
        }
      } catch {
        failure = (error as? ProviderError) ?? .network(error.localizedDescription)
      }
      try Task.checkCancellation()

      if reply.isComplete {
        // Nothing usable came of it, and nothing was acted on: ask again.
        if !isReported, Self.isWorthRepeating(reply), failures < retries.limit {
          failures += 1
          deliver(.usage(reply.usage))
          Log.provider.notice("asking again after a reply without a usable call")
          continue
        }
        report()
        return reply
      }

      let error = failure ?? .streamInterrupted("The reply ended early.")
      let isPaid = reply.usage != TokenUsage()
      if !reply.calls.isEmpty {
        // These calls may have run already. A second reply could run them again.
        if isPaid { deliver(.usage(reply.usage)) }
        throw ProviderError.streamInterrupted(Self.describe(error))
      }
      if Self.isInvalidThinking(error), !options.dropsInvalidThinking {
        Log.provider.fault("earlier thinking no longer matches the conversation, dropping it")
        mended.withLock { _ = $0.insert(request.taskID) }
        options.dropsInvalidThinking = true
        continue
      }
      // Before the first event the transport has already tried again as often as it makes sense.
      guard reply.hasStarted || failure == nil, error.isTransient, failures < retries.limit,
        let delay = retries.delay(afterFailures: failures, error)
      else { throw error }
      failures += 1
      if isPaid { deliver(.usage(reply.usage)) }
      Log.provider.notice("the reply broke off before any action, trying again")
      try await retries.sleep(delay)
    }
  }

  /// The model tried to call a tool and failed at its schema, so there's nothing to act on. The
  /// documentation says to discard such a reply and send the request again, a limited number of times.
  private static func isWorthRepeating(_ reply: ReplyAssembler) -> Bool {
    guard reply.calls.isEmpty else { return false }
    return reply.stopReason == .schemaEnforcementFailed
      || (reply.stopReason == .toolUse && reply.hasOpenCall)
  }

  /// The one error the documentation tells to recognize by its text, and only by this part of it.
  private static func isInvalidThinking(_ error: ProviderError) -> Bool {
    guard case .badRequest(let message) = error else { return false }
    return message.contains("The block is bound to a different conversation")
  }

  private static func describe(_ error: ProviderError) -> String {
    switch error {
    case .streamInterrupted(let message), .network(let message), .badRequest(let message),
      .server(_, let message):
      message
    case .overloaded: "Claude is overloaded."
    case .rateLimited: "Claude's rate limit was reached."
    default: "The reply broke off."
    }
  }

  private func log(_ reply: ReplyAssembler, of request: ModelRequest) {
    let usage = reply.usage
    Log.provider.info(
      """
      turn \(request.turn): \(usage.input) new, \(usage.cacheRead) cached, \
      \(usage.cacheWrite5m + usage.cacheWrite1h) written, \(usage.output) out, \
      \(reply.calls.count) calls
      """)
    if request.turn > 1, usage.cacheRead == 0, usage.promptTokens > 2_000 {
      Log.provider.notice("turn \(request.turn) read nothing from the prompt cache")
    }
  }

  // MARK: Compaction

  public func compactionAdvice(
    for conversation: Conversation, lastUsage: TokenUsage?
  ) -> CompactionAdvice {
    CompactionPolicy.advice(for: conversation, lastUsage: lastUsage)
  }

  /// Has the API summarize the older turns and keeps the newest as they are.
  ///
  /// When it can't, pictures and element lists are taken out of the older turns instead (D-009). A
  /// conversation too short to compact comes back unchanged. To compact in the background, let the
  /// conversation grow meanwhile and apply the returned first item with `Conversation.compact`.
  public func compact(_ request: ModelRequest) async throws -> (Conversation, TokenUsage) {
    guard let cut = CompactionPolicy.cut(in: request.conversation.items) else {
      return (request.conversation, TokenUsage())
    }
    var conversation = request.conversation
    var head = request
    head.conversation = conversation.prefix(cut)
    var spent = TokenUsage()
    do {
      if let history = try await summary(of: head, spent: &spent) {
        conversation.compact(first: cut, into: history)
        return (conversation, spent)
      }
    } catch ProviderError.badRequest, ProviderError.contextTooLong {
      Log.provider.notice("the API can't compact this conversation")
    }
    Log.provider.notice("no summary, taking old pictures out instead")
    conversation.compact(first: cut, into: Self.pruned(head))
    return (conversation, spent)
  }

  /// Nil when the API answered without a summary.
  private func summary(
    of request: ModelRequest, spent: inout TokenUsage
  ) async throws -> CompactedHistory? {
    var options = await options(for: request)
    options.showsUpdates = false
    options.summaryInstructions = Prompts.compaction
    options.maxTokens = max(CompactionPolicy.summaryTokens, request.maxOutputTokens)
    for attempt in 1...2 {
      let used = Mutex(TokenUsage())
      defer { spent = spent + used.withLock { $0 } }
      let reply = try await run(
        request, options: options,
        deliver: { event in
          if case .usage(let usage) = event { used.withLock { $0 = $0 + usage } }
        })
      if reply.stopReason == .compaction, let text = reply.summary {
        return CompactedHistory(
          providerID: Self.providerID,
          rawContent: HistoryRecord.summary(content: reply.rawContent).data,
          summary: text)
      }
      switch reply.stopReason {
      case .maxTokens where attempt == 1: options.maxTokens = CompactionPolicy.longSummaryTokens
      case .toolUse where attempt == 1:
        // It called a tool instead of writing. The API's own prompt may do better.
        options.summaryInstructions = ""
      default: return nil
      }
    }
    return nil
  }

  private static func pruned(_ request: ModelRequest) -> CompactedHistory {
    let encoder = MessageEncoder(
      hasComputerTools: request.includesComputerTools,
      hasTools: request.includesComputerTools || !request.tools.isEmpty, omitsScreen: true)
    var joint = Joint()
    var messages: [Data] = []
    for item in request.conversation.items {
      let (segment, next) = encoder.encode(item, after: joint)
      if !segment.bytes.isEmpty { messages.append(segment.bytes) }
      joint = next
    }
    let record = HistoryRecord.pruned(
      messages: Data(messages.joined(separator: Data(",".utf8))),
      startsWithSummary: HistoryRecord.holdsSummary(request.conversation))
    return CompactedHistory(
      providerID: providerID, rawContent: record.data, summary: request.conversation.transcript)
  }
}

/// How often and how patiently a reply that broke off is asked for again. The transport handles
/// everything before the first event; this is for what comes after.
struct ReplyRetries: Sendable {
  var limit = 2
  /// The user is watching. Beyond this, it's better to say what's wrong.
  var longestWait = Duration.seconds(20)
  var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  /// Adds up to a quarter, so many clients don't come back at the same moment.
  var jitter: @Sendable () -> Double = { .random(in: 0...0.25) }

  /// Nil when waiting that long makes no sense.
  func delay(afterFailures failures: Int, _ error: ProviderError) -> Duration? {
    if case .rateLimited(let asked?) = error { return asked <= longestWait ? asked : nil }
    let milliseconds = 300 * Double(1 << (2 * min(failures, 4))) * (1 + jitter())
    return min(.milliseconds(Int(milliseconds)), longestWait)
  }
}
