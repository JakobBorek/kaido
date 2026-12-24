import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

/// The provider from request to events: retries, broken connections, cancellation.
struct StreamTests {
  private static let conversation = Conversation([
    .user(UserTurn(content: [.instruction("Go")]))
  ])

  /// Thinking, text, two calls with thinking in between.
  private static let reply =
    Recording.start() + Recording.thinking(0, signature: "one") + Recording.text(1, "On", " it")
    + Recording.member(2, id: "toolu_a", "left_click", #"{"coordinate":[640,60]}"#)
    + Recording.thinking(3, signature: "two")
    + Recording.tool(4, id: "toolu_b", "say", [#"{"text":"#, #""Done"}"#])
    + Recording.end("tool_use")

  private struct Outcome {
    var events: [ModelStreamEvent] = []
    var error: ProviderError?

    var calls: [ToolCall] {
      events.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }
    }
    var turns: [AssistantTurn] {
      events.compactMap { if case .finished(let turn) = $0 { turn } else { nil } }
    }
    var starts: Int { events.count { if case .started = $0 { true } else { false } } }
    var usages: [TokenUsage] {
      events.compactMap { if case .usage(let usage) = $0 { usage } else { nil } }
    }
  }

  private func run(
    _ transport: ScriptedTransport, waits: Locked<[Duration]> = Locked([]),
    conversation: Conversation = conversation
  ) async -> Outcome {
    let provider = ClaudeModelProvider(
      transport: transport, catalog: ScriptedCatalog(), retries: .recording(waits))
    var outcome = Outcome()
    do {
      for try await event in provider.stream(.test(conversation)) { outcome.events.append(event) }
    } catch {
      outcome.error = error as? ProviderError
    }
    return outcome
  }

  @Test func aReply() async {
    let transport = ScriptedTransport([.recording(Self.reply)])
    let outcome = await run(transport)
    #expect(outcome.error == nil)
    #expect(outcome.calls.map(\.id) == ["toolu_a", "toolu_b"])
    #expect(outcome.turns.count == 1)
    #expect(outcome.turns.first?.toolCalls == outcome.calls)
    #expect(outcome.turns.first?.text == "On it")
    #expect(
      outcome.usages == [TokenUsage(input: 120, output: 90, cacheRead: 9000, cacheWrite5m: 3000)])
    // Usage, then the finished turn, and nothing after it.
    #expect(
      ReplyAssemblerTests.names(outcome.events).suffix(2) == ["usage 12120 90", "finished toolUse"])
    #expect(transport.requests.value.count == 1)
  }

  /// The connection breaks at every byte of the reply. Whatever happens, no call comes twice, a reply
  /// with delivered calls is never asked for again, and one without is, until it's whole.
  @Test func brokenAtEveryByte() async throws {
    let whole = await run(ScriptedTransport([.recording(Self.reply)]))
    let firstCall = try #require(Self.reply.range(of: "\"index\":2}\n\n"))
    let firstCallEnd = Self.reply[..<firstCall.upperBound].utf8.count
    let stopReason = try #require(Self.reply.range(of: "event: message_stop"))
    let lastEnd = Self.reply[..<stopReason.lowerBound].utf8.count

    let timeline = Recording.timeline(Self.reply)
    await withTaskGroup(of: Void.self) { group in
      for cut in 0..<Self.reply.utf8.count {
        let arrived = timeline.filter { $0.end <= cut }.map(\.event)
        // Broken connections end with an error or, behind some proxies, without one.
        let error: ProviderError? = cut.isMultiple(of: 2) ? .network("connection lost") : nil
        group.addTask {
          let transport = ScriptedTransport([
            .init(events: arrived, error: error), .init(events: timeline.map(\.event)),
          ])
          let outcome = await run(transport)
          let requests = transport.requests.value
          let ids = outcome.calls.map(\.id)
          #expect(Set(ids).count == ids.count, "a call came twice at \(cut)")
          if cut >= lastEnd {
            #expect(outcome.turns == whole.turns, "complete at \(cut)")
            #expect(requests.count == 1)
          } else if cut >= firstCallEnd {
            #expect(requests.count == 1, "asked again after a call at \(cut)")
            #expect(outcome.turns.isEmpty)
            #expect(["toolu_a", "toolu_b"].starts(with: ids))
            #expect(!ids.isEmpty)
            guard case .streamInterrupted = outcome.error else {
              Issue.record("ended with \(String(describing: outcome.error)) at \(cut)")
              return
            }
          } else if arrived.isEmpty, error != nil {
            // Nothing arrived: the transport has retried already.
            #expect(outcome.error == error)
            #expect(requests.count == 1)
          } else {
            #expect(outcome.turns == whole.turns, "not made whole at \(cut)")
            #expect(requests.count == 2)
            #expect(requests.first?.body == requests.last?.body)
          }
        }
      }
    }
  }

  @Test func aSecondTryStartsOver() async {
    let waits = Locked<[Duration]>([])
    let cut = Self.reply.range(of: "\"index\":1}\n\n").map {
      Self.reply[..<$0.upperBound].utf8.count
    }
    let transport = ScriptedTransport([
      .recording(Self.reply, cutAt: cut ?? 0, error: .overloaded),
      .recording(Self.reply, cutAt: cut ?? 0, error: .server(status: 500, message: "oops")),
      .recording(Self.reply),
    ])
    let outcome = await run(transport, waits: waits)
    #expect(outcome.starts == 3)
    #expect(outcome.turns.first?.text == "On it")
    // Broken replies cost money too. The last count is the finished turn's.
    #expect(outcome.usages.map(\.output) == [1, 1, 90])
    #expect(waits.value == [.milliseconds(300), .milliseconds(1200)])
  }

  @Test func givesUpAfterThreeTries() async {
    let broken = ScriptedTransport.Reply.recording(Self.reply, cutAt: 600, error: .overloaded)
    let transport = ScriptedTransport([broken, broken, broken, .recording(Self.reply)])
    let outcome = await run(transport)
    #expect(outcome.error == .overloaded)
    #expect(transport.requests.value.count == 3)
  }

  @Test func waitsAsLongAsTheServerAsks() async {
    let waits = Locked<[Duration]>([])
    let limited = { (wait: Duration) in
      ScriptedTransport.Reply.recording(
        Self.reply, cutAt: 600, error: .rateLimited(retryAfter: wait))
    }
    let patient = ScriptedTransport([limited(.seconds(7)), .recording(Self.reply)])
    #expect(await run(patient, waits: waits).error == nil)
    #expect(waits.value == [.seconds(7)])
    // Nobody waits a minute in front of the screen. The app says what's wrong instead.
    let outcome = await run(ScriptedTransport([limited(.seconds(60)), .recording(Self.reply)]))
    #expect(outcome.error == .rateLimited(retryAfter: .seconds(60)))
  }

  @Test(arguments: [
    ProviderError.invalidCredential, .billing("no credit"), .badRequest("nope"), .contextTooLong,
    .dataRetentionRequired("retention"), .modelUnavailable("gone"),
  ])
  func errorsThatWontGoAway(_ error: ProviderError) async {
    let transport = ScriptedTransport([.failure(error), .recording(Self.reply)])
    #expect(await run(transport).error == error)
    #expect(transport.requests.value.count == 1)
  }

  /// The documentation: switch this one conversation to dropping invalid thinking, for good.
  @Test func thinkingThatNoLongerMatches() async throws {
    let message =
      "messages.1.content.0: Invalid `signature` in `thinking` block. The block is bound to a "
      + "different conversation. Remove the block, or set `x` to \"drop_block\"."
    let transport = ScriptedTransport([
      .failure(.badRequest(message)), .recording(Self.reply), .recording(Self.reply),
      .recording(Self.reply),
    ])
    let provider = ClaudeModelProvider(transport: transport, catalog: ScriptedCatalog())
    for try await _ in provider.stream(.test(Self.conversation)) {}
    for try await _ in provider.stream(.test(Self.conversation)) {}
    var other = ModelRequest.test(Self.conversation)
    other.taskID = TaskID()
    for try await _ in provider.stream(other) {}

    let dropping = transport.requests.value.map { Body.text($0).contains("drop_block") }
    #expect(dropping == [false, true, true, false])
    #expect(transport.requests.value.allSatisfy { APIRules.violations(in: $0) == [] })
  }

  /// A strict call that never matched its schema: nothing to act on, so ask again, but not forever.
  @Test(arguments: ["schema_enforcement_failed", "tool_use"])
  func aReplyWithoutAUsableCall(_ reason: String) async {
    let failed = ScriptedTransport.Reply.recording(
      Recording.start() + Recording.tool(0, id: "x", "say", [#"{"te"#], closes: false)
        + Recording.end(reason))
    let recovering = ScriptedTransport([failed, .recording(Self.reply)])
    let outcome = await run(recovering)
    #expect(outcome.calls.map(\.id) == ["toolu_a", "toolu_b"])
    #expect(outcome.turns.count == 1)
    #expect(outcome.usages.count == 2)

    let stubborn = ScriptedTransport([failed, failed, failed, .recording(Self.reply)])
    let given = await run(stubborn)
    #expect(stubborn.requests.value.count == 3)
    #expect(given.turns.count == 1)
    #expect(given.turns.first?.toolCalls.isEmpty == true)
    #expect(given.turns.first.map { String(decoding: $0.rawContent, as: UTF8.self) } == "[]")
  }

  /// Once a call ran, the reply stands, whatever it ended with.
  @Test func aFailedSchemaAfterACall() async {
    let transport = ScriptedTransport([
      .recording(
        Recording.start() + Recording.member(0, id: "a", "screenshot", "{}")
          + Recording.tool(1, id: "b", "say", [#"{"te"#], closes: false)
          + Recording.end("schema_enforcement_failed"))
    ])
    let outcome = await run(transport)
    #expect(outcome.turns.first?.stopReason == .schemaEnforcementFailed)
    #expect(outcome.turns.first?.toolCalls.map(\.id) == ["a"])
    #expect(transport.requests.value.count == 1)
  }

  @Test func aRefusalIsATurnAndNotAnError() async {
    let refusal = Recording.end(
      "refusal", details: #"{"type":"refusal","category":"bio","explanation":null}"#)
    let transport = ScriptedTransport([.recording(Recording.start() + refusal)])
    let outcome = await run(transport)
    #expect(outcome.error == nil)
    #expect(outcome.turns.first?.stopReason == .refusal(category: "bio", explanation: nil))
    #expect(transport.requests.value.count == 1)
  }

  /// The turn is out before the connection ends: a server that keeps it open holds nothing up.
  @Test(.timeLimit(.minutes(1))) func doesNotWaitForTheConnectionToClose() async {
    var reply = ScriptedTransport.Reply.recording(Self.reply)
    reply.hangs = true
    let outcome = await run(ScriptedTransport([reply]))
    #expect(outcome.turns.count == 1)
  }

  @Test(.timeLimit(.minutes(1))) func cancellingAbortsTheRequest() async throws {
    var silent = ScriptedTransport.Reply.recording(Recording.start())
    silent.hangs = true
    let transport = ScriptedTransport([silent])
    let provider = ClaudeModelProvider(transport: transport, catalog: ScriptedCatalog())
    let hasStarted = Locked(false)
    let task = Task {
      for try await event in provider.stream(.test(Self.conversation)) {
        if case .started = event { hasStarted.value = true }
      }
    }
    while !hasStarted.value { try await Task.sleep(for: .milliseconds(1)) }
    task.cancel()
    while transport.cancellations.value == 0 { try await Task.sleep(for: .milliseconds(1)) }
    #expect(transport.requests.value.count == 1)
  }

  /// Stop during the wait between two tries: no second request goes out.
  @Test(.timeLimit(.minutes(1))) func cancellingWhileWaiting() async throws {
    let isWaiting = Locked(false)
    let transport = ScriptedTransport([
      .recording(Self.reply, cutAt: 600, error: .overloaded), .recording(Self.reply),
    ])
    let provider = ClaudeModelProvider(
      transport: transport, catalog: ScriptedCatalog(),
      retries: ReplyRetries(sleep: { _ in
        isWaiting.value = true
        try await Task.sleep(for: .seconds(3600))
      }))
    let task = Task { for try await _ in provider.stream(.test(Self.conversation)) {} }
    while !isWaiting.value { try await Task.sleep(for: .milliseconds(1)) }
    task.cancel()
    _ = await task.result
    #expect(transport.requests.value.count == 1)
  }

  @Test func modelsAndPrices() async throws {
    let ids = [
      "claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5", "claude-opus-4-8",
      "claude-opus-4-7", "claude-haiku-4-5-20251001", "claude-3-5-sonnet-20241022",
      "claude-opus-4-20250514", "claude-next-7", "claude-mythos-preview",
    ]
    let transport = ScriptedTransport([.recording(Self.reply)])
    let provider = ClaudeModelProvider(
      transport: transport,
      catalog: ScriptedCatalog(models: ids.map { ModelInfo(id: $0, displayName: $0) }))
    // Only what can operate a computer, and whatever comes next.
    #expect(
      try await provider.availableModels().map(\.id) == [
        "claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5", "claude-opus-4-8",
        "claude-next-7",
      ])
    #expect(await provider.model(for: .fastest, override: nil) == "claude-sonnet-5-6")
    #expect(provider.cost(of: TokenUsage(input: 1_000_000, output: 100_000), model: "x") == 6)
    #expect(provider.descriptor.isMetered && provider.descriptor.supportsKeyframes)
    try await provider.warmUp()
    #expect(transport.warmUps.value == 1)
    #expect(transport.requests.value.isEmpty, "warming up must not cost anything")

    var request = ModelRequest.test(Self.conversation, speed: .fastest)
    request.modelOverride = "claude-opus-4-8"
    for try await _ in provider.stream(request) {}
    #expect(Body.text(transport.requests.value[0]).hasPrefix(#"{"model":"claude-opus-4-8""#))
  }

  /// The first answer took six seconds, because the instructions had to be read first.
  @Test func instructionsAreReadAheadOnce() async throws {
    let transport = ScriptedTransport([.recording(Self.reply), .recording(Self.reply)])
    transport.sendTime.value = .milliseconds(60)
    let provider = ClaudeModelProvider(transport: transport, catalog: ScriptedCatalog())
    let request = ModelRequest.test(Self.conversation)
    let reading = Task { try await provider.readAhead(request) }
    while transport.sent.value.isEmpty { await Task.yield() }
    // A request that comes meanwhile waits for the reading instead of starting its own.
    for try await _ in provider.stream(request) {}
    let event = try #require(try await reading.value)
    #expect(event.usage.cacheWrite1h == 9000 && event.usage.output == 0)
    #expect(event.costUSD > 0, "it's counted like everything else")
    let body = Body.text(transport.sent.value[0])
    #expect(body.contains(#""max_tokens":0"#) && !body.contains(#""stream""#))
    // Byte for byte the same start, or it would be for nothing.
    let real = Body.text(transport.requests.value[0])
    func shared(_ text: String) -> Substring? {
      guard let start = text.range(of: ",\"tools\":"), let end = text.range(of: ",\"messages\":")
      else {
        return nil
      }
      return text[start.lowerBound..<end.lowerBound]
    }
    #expect(shared(body) != nil && shared(body) == shared(real))
    #expect(try await provider.readAhead(request) == nil, "still fresh")
    #expect(transport.sent.value.count == 1)
  }

  /// Haiku answers sooner without a thinking phase. The larger models refuse to go without one.
  @Test func onlyHaikuActsWithoutThinking() async throws {
    func thinking(_ model: String, _ effort: ReasoningEffort) async throws -> String {
      let transport = ScriptedTransport([.recording(Self.reply)])
      let provider = ClaudeModelProvider(transport: transport, catalog: ScriptedCatalog())
      var request = ModelRequest.test(Self.conversation)
      (request.modelOverride, request.effort) = (model, effort)
      for try await _ in provider.stream(request) {}
      let body = Body.text(transport.requests.value[0])
      return body.contains(#""thinking":{"type":"disabled"}"#) ? "disabled" : "adaptive"
    }
    #expect(try await thinking("claude-haiku-5-5", .low) == "disabled")
    #expect(try await thinking("claude-haiku-5-5", .medium) == "adaptive", "when it's stuck")
    #expect(try await thinking("claude-sonnet-5-6", .low) == "adaptive")
    #expect(try await thinking("claude-opus-5-6", .low) == "adaptive")
  }
}
