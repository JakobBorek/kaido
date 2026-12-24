import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

struct CompactionTests {
  /// A recorded summary: the block arrives whole, and the cost is reported per iteration.
  static func summary(_ text: String, signature: String = "EuYB+/=") -> String {
    Recording.start(usage: #"{"input_tokens":0,"output_tokens":0}"#)
      + "event: ping\ndata: {\"type\":\"ping\"}\n\n"
      + Recording.block(
        0,
        #"{"type":"compaction","content":\#(Recording.quoted(text)),"signature":"\#(signature)"}"#)
        + """
        event: message_delta
        data: {"type":"message_delta","delta":{"stop_reason":"compaction","stop_sequence":null},\
        "usage":{"input_tokens":0,"output_tokens":0,"iterations":[{"type":"compaction",\
        "input_tokens":200,"output_tokens":900,"cache_read_input_tokens":80000}]}}

        event: message_stop
        data: {"type":"message_stop"}


        """
  }

  /// `count` user turns with a reply between each two.
  static func conversation(turns count: Int, facts: String = "app: Mail") throws -> Conversation {
    var conversation = Conversation()
    var call: ToolCall?
    for turn in 1...count {
      var user = UserTurn(content: [
        .context("\(facts) \(turn)"),
        .image(.fake("shot \(turn)", sequence: UInt64(turn)), note: nil),
      ])
      if let call {
        user.results = [ToolResult(call, .ok)]
      } else {
        user.content.insert(.instruction("Sort my mail"), at: 0)
      }
      conversation.append(user)
      guard turn < count else { break }
      let reply = try AssistantTurn(
        recording: Recording.start() + Recording.thinking(0, signature: "s\(turn)")
          + Recording.member(1, id: "toolu_\(turn)", "left_click", #"{"coordinate":[1,2]}"#)
          + Recording.end("tool_use"))
      conversation.append(reply)
      call = reply.toolCalls.first
    }
    return conversation
  }

  private func provider(_ transport: ScriptedTransport) -> ClaudeModelProvider {
    ClaudeModelProvider(
      transport: transport, catalog: ScriptedCatalog(), retries: .recording(Locked([])))
  }

  @Test func theWholeWay() async throws {
    let conversation = try Self.conversation(turns: 5)
    let request = ModelRequest.test(conversation)
    let transport = ScriptedTransport([
      .recording(Self.summary("Sorted \"A\"\nto C.")),
      .recording(Recording.start() + Recording.text(0, "ok") + Recording.end("end_turn")),
    ])
    let provider = provider(transport)
    let (compacted, usage) = try await provider.compact(request)
    #expect(usage == TokenUsage(input: 200, output: 900, cacheRead: 80_000))

    // The newest two user turns stay, and the reply before them: that's where an earlier request ended.
    #expect(compacted.items.count == 5)
    #expect(Array(compacted.items.dropFirst()) == Array(conversation.items.suffix(4)))
    guard case .compacted(let history) = compacted.items[0] else {
      Issue.record("no summary at the start")
      return
    }
    #expect(history.summary == "Sorted \"A\"\nto C.")
    #expect(
      String(decoding: history.rawContent, as: UTF8.self)
        == #"[{"content":"Sorted \"A\"\nto C.","signature":"EuYB+/=","type":"compaction"}]"#)

    // The request for it: exactly the messages of the third request, plus what the docs ask for.
    let asked = transport.requests.value[0]
    #expect(APIRules.violations(in: asked) == [])
    #expect(asked.headers == ["anthropic-beta": "compact-2026-09-04"])
    #expect(
      Body.text(asked).hasPrefix(
        #"{"model":"claude-opus-5-6","max_tokens":16000,"stream":true,"thinking":{"type":"adaptive"},"output_config":{"effort":"low"},"tool_choice":{"type":"auto"},"compaction":{"type":"summarize","instructions":"Summarize this session"#
      ))
    let options = RequestOptions(model: "claude-opus-5-6")
    let third = try RequestBuilder().build(.test(conversation.prefix(5)), options: options)
    #expect(try Body.messages(asked) == Body.messages(third))
    let preamble = { (wire: WireRequest) in
      Body.text(wire).range(of: ",\"tools\":").map { Body.text(wire)[$0.lowerBound...] }
    }
    #expect(preamble(asked) == preamble(third), "tools and system must be the same")

    // The next request: the block first, unchanged, then the kept turns word for word.
    for try await _ in provider.stream(.test(compacted)) {}
    let next = transport.requests.value[1]
    #expect(APIRules.violations(in: next) == [])
    #expect(next.headers == ["anthropic-beta": "compact-2026-09-04"])
    let fifth = try RequestBuilder().build(request, options: options)
    let kept = try Body.messages(fifth).dropFirst(Body.messages(third).count)
    #expect(
      try Body.messages(next)
        == #"{"role":"assistant","content":\#(String(decoding: history.rawContent, as: UTF8.self))}"#
        + kept)
  }

  /// A second compaction summarizes the first summary too, and only one block remains.
  @Test func compactingAgain() async throws {
    let transport = ScriptedTransport([
      .recording(Self.summary("First.", signature: "one")),
      .recording(Self.summary("Second.", signature: "two")),
    ])
    let provider = provider(transport)
    var (conversation, _) = try await provider.compact(.test(Self.conversation(turns: 5)))
    // Too short now: nothing older than what's kept.
    let (same, nothing) = try await provider.compact(.test(conversation))
    #expect(same == conversation)
    #expect(nothing == TokenUsage())
    #expect(transport.requests.value.count == 1)

    let more = try Self.conversation(turns: 4)
    for case .assistant(let turn) in more.items.suffix(3).prefix(2) {
      var turn = turn
      turn.toolCalls = []
      turn.rawContent = Data(#"[{"type":"text","text":"Next"}]"#.utf8)
      conversation.append(turn)
      conversation.append(UserTurn(content: [.instruction("More")]))
    }
    let (again, _) = try await provider.compact(.test(conversation))
    let asked = transport.requests.value[1]
    #expect(APIRules.violations(in: asked) == [])
    #expect(Body.text(asked).contains(#""signature":"one""#))
    let next = try RequestBuilder().build(.test(again), options: RequestOptions(model: "m"))
    #expect(APIRules.violations(in: next) == [])
    #expect(!Body.text(next).contains(#""signature":"one""#))
    #expect(Body.text(next).contains(#""signature":"two""#))
  }

  /// No summary to be had: old pictures and element lists go, words and actions stay, and from then
  /// on the API is told to drop the thinking that no longer fits.
  @Test func pruningInstead() async throws {
    let refusal = ScriptedTransport.Reply.recording(Recording.start() + Recording.end("refusal"))
    for failure in [
      refusal, .failure(.badRequest("beta not available")), .failure(.contextTooLong),
    ] {
      let transport = ScriptedTransport([
        failure,
        .recording(Recording.start() + Recording.text(0, "ok") + Recording.end("end_turn")),
        .recording(Self.summary("All of it.")),
      ])
      let provider = provider(transport)
      let conversation = try Self.conversation(turns: 5)
      let (pruned, _) = try await provider.compact(.test(conversation))
      #expect(Array(pruned.items.dropFirst()) == Array(conversation.items.suffix(4)))
      guard case .compacted(let history) = pruned.items[0] else {
        Issue.record("nothing was pruned")
        return
      }
      #expect(history.summary?.contains("User: Sort my mail") == true)
      #expect(history.summary?.contains(#"Did: left_click {"coordinate":[1,2]}"#) == true)

      for try await _ in provider.stream(.test(pruned)) {}
      let next = transport.requests.value[1]
      #expect(APIRules.violations(in: next) == [])
      #expect(next.headers == ["anthropic-beta": "thinking-binding-controls-2026-08-01"])
      let text = Body.text(next)
      #expect(text.contains(#""block_binding":{"prefix_mismatch_behavior":"drop_block"}"#))
      #expect(text.contains("Sort my mail"))
      for gone in 1...3 {
        #expect(!text.contains(Data("shot \(gone)".utf8).base64EncodedString()))
        #expect(!text.contains("app: Mail \(gone)"))
      }
      for kept in 4...5 {
        #expect(text.contains(Data("shot \(kept)".utf8).base64EncodedString()))
        #expect(text.contains("app: Mail \(kept)"))
      }

      // Later the API can summarize the pruned history after all.
      var longer = pruned
      for case .assistant(let turn) in conversation.items.suffix(4) {
        longer.append(
          AssistantTurn(
            providerID: "claude", model: turn.model,
            rawContent: Data(#"[{"type":"text","text":"Next"}]"#.utf8), text: "Next", toolCalls: [],
            stopReason: .endTurn))
        longer.append(UserTurn(content: [.instruction("More")]))
      }
      let (summarized, _) = try await provider.compact(.test(longer))
      let asked = transport.requests.value[2]
      #expect(APIRules.violations(in: asked) == [])
      #expect(
        asked.headers["anthropic-beta"] == "compact-2026-09-04,thinking-binding-controls-2026-08-01"
      )
      #expect(HistoryRecord.holdsSummary(summarized))
      #expect(!HistoryRecord.isPruned(summarized))
    }
  }

  /// Pruning a conversation that starts with a summary keeps the summary and its header.
  @Test func pruningAfterASummary() async throws {
    let transport = ScriptedTransport([
      .recording(Self.summary("First.")), .failure(.contextTooLong),
      .recording(Recording.start() + Recording.end("end_turn")),
    ])
    let provider = provider(transport)
    var (conversation, _) = try await provider.compact(.test(Self.conversation(turns: 5)))
    for index in 0..<3 {
      conversation.append(
        AssistantTurn(
          providerID: "claude", model: "m", rawContent: Data(#"[{"type":"text","text":"n"}]"#.utf8),
          text: "n", toolCalls: [], stopReason: .endTurn))
      conversation.append(UserTurn(content: [.instruction("More \(index)")]))
    }
    let (pruned, _) = try await provider.compact(.test(conversation))
    for try await _ in provider.stream(.test(pruned)) {}
    let next = transport.requests.value[2]
    #expect(APIRules.violations(in: next) == [])
    #expect(
      try Body.messages(next).hasPrefix(#"{"role":"assistant","content":[{"content":"First.""#))
    #expect(
      next.headers["anthropic-beta"] == "compact-2026-09-04,thinking-binding-controls-2026-08-01")
  }

  /// A cut-off summary gets more room, and a tool call in its place gets the API's own prompt.
  @Test func secondAttempts() async throws {
    let cutOff = ScriptedTransport([
      .recording(Recording.start() + Recording.end("max_tokens")), .recording(Self.summary("Ok.")),
    ])
    let (_, usage) = try await provider(cutOff).compact(.test(Self.conversation(turns: 4)))
    #expect(Body.text(cutOff.requests.value[1]).contains(#""max_tokens":64000"#))
    #expect(usage.output == 90 + 900, "both attempts cost money")

    let distracted = ScriptedTransport([
      .recording(
        Recording.start() + Recording.member(0, id: "a", "screenshot", "{}")
          + Recording.end("tool_use")), .recording(Self.summary("Ok.")),
    ])
    let (compacted, _) = try await provider(distracted).compact(.test(Self.conversation(turns: 4)))
    #expect(
      Body.text(distracted.requests.value[1]).contains(#""compaction":{"type":"summarize"},"#))
    #expect(HistoryRecord.holdsSummary(compacted))
  }

  /// A lost connection is no reason to give up the history. The caller hears about it.
  @Test(arguments: [
    ProviderError.network("offline"), .overloaded, .invalidCredential, .billing("x"),
  ])
  func passingTroubles(_ error: ProviderError) async throws {
    let provider = provider(ScriptedTransport([.failure(error)]))
    let request = ModelRequest.test(try Self.conversation(turns: 5))
    await #expect(throws: error) { _ = try await provider.compact(request) }
  }

  /// Compacting beside a running task: what came in meanwhile stays behind the summary.
  @Test func inTheBackground() async throws {
    let provider = provider(ScriptedTransport([.recording(Self.summary("Ok."))]))
    let whole = try Self.conversation(turns: 7)
    let start = whole.prefix(9)
    let (compacted, _) = try await provider.compact(.test(start))
    guard case .compacted(let history) = compacted.items[0] else { return }
    var current = whole
    current.compact(first: start.items.count - compacted.items.count + 1, into: history)
    let wire = try RequestBuilder().build(.test(current), options: RequestOptions(model: "m"))
    #expect(APIRules.violations(in: wire) == [])
    #expect(current.items.last == whole.items.last)
  }

  // MARK: Advice

  private func usage(_ tokens: Int) -> TokenUsage {
    TokenUsage(input: 100, output: 400, cacheRead: tokens - 500)
  }

  @Test func adviceFollowsTheRealTokenCount() throws {
    let provider = provider(ScriptedTransport([]))
    // Enough text that the count could be true.
    let long = try Self.conversation(
      turns: 40, facts: String(repeating: "e1 Button ", count: 4_000))
    #expect(provider.compactionAdvice(for: long, lastUsage: usage(99_999)) == .unnecessary)
    #expect(provider.compactionAdvice(for: long, lastUsage: usage(100_000)) == .recommended)
    #expect(provider.compactionAdvice(for: long, lastUsage: usage(799_999)) == .recommended)
    #expect(provider.compactionAdvice(for: long, lastUsage: usage(800_000)) == .required)
  }

  /// Right after a compaction the last count still describes the long history.
  @Test func anOutdatedCountDoesNotCompactTwice() async throws {
    let provider = provider(ScriptedTransport([.recording(Self.summary("Ok."))]))
    let long = try Self.conversation(
      turns: 40, facts: String(repeating: "e1 Button ", count: 1_000))
    #expect(provider.compactionAdvice(for: long, lastUsage: usage(150_000)) == .recommended)
    let (short, _) = try await provider.compact(.test(long))
    #expect(provider.compactionAdvice(for: short, lastUsage: usage(150_000)) == .unnecessary)
  }

  @Test func adviceWithoutACount() throws {
    let provider = provider(ScriptedTransport([]))
    let short = try Self.conversation(turns: 10)
    #expect(provider.compactionAdvice(for: short, lastUsage: nil) == .unnecessary)
    let long = try Self.conversation(turns: 60, facts: String(repeating: "e1 Button ", count: 800))
    #expect(provider.compactionAdvice(for: long, lastUsage: nil) == .recommended)
    #expect(provider.compactionAdvice(for: Conversation(), lastUsage: nil) == .unnecessary)
  }

  /// Pictures are cheap in tokens but slow to upload, and the API counts them.
  @Test func adviceCountsPictures() throws {
    func conversation(pictures: Int, bytes: Int) throws -> Conversation {
      var conversation = try Self.conversation(turns: 3)
      let image = EncodedImage(
        data: Data(count: bytes), format: .jpeg,
        geometry: FrameGeometry(
          displayID: 1, region: .zero, imageSize: PixelSize(width: 28, height: 28)),
        frameSequence: 1, capturedAt: MonotonicTime(nanoseconds: 1))
      conversation.append(
        UserTurn(content: Array(repeating: .image(image, note: nil), count: pictures)))
      return conversation
    }
    let provider = provider(ScriptedTransport([]))
    let advice = { provider.compactionAdvice(for: $0, lastUsage: self.usage(20_000)) }
    #expect(try advice(conversation(pictures: 30, bytes: 150_000)) == .unnecessary)
    #expect(try advice(conversation(pictures: 45, bytes: 150_000)) == .recommended)
    #expect(try advice(conversation(pictures: 535, bytes: 100)) == .unnecessary)
    #expect(try advice(conversation(pictures: 545, bytes: 100)) == .required)
  }

  @Test func smallerWindowsFillUpSooner() throws {
    var conversation = try Self.conversation(
      turns: 40, facts: String(repeating: "e1 Button ", count: 4_000))
    var old = try AssistantTurn(
      recording: Recording.start(model: "claude-opus-4-5") + Recording.text(0, "x")
        + Recording.end("end_turn"))
    old.model = "claude-opus-4-5-20251101"
    conversation.append(old)
    conversation.append(UserTurn(content: [.instruction("Go on")]))
    let provider = provider(ScriptedTransport([]))
    #expect(provider.compactionAdvice(for: conversation, lastUsage: usage(150_000)) == .recommended)
    #expect(provider.compactionAdvice(for: conversation, lastUsage: usage(165_000)) == .required)
  }

  // MARK: The cut

  @Test func theCutLiesAfterAUserTurn() throws {
    #expect(CompactionPolicy.cut(in: []) == nil)
    for turns in 1...2 {
      #expect(CompactionPolicy.cut(in: try Self.conversation(turns: turns).items) == nil)
    }
    for turns in 3...12 {
      let items = try Self.conversation(turns: turns).items
      let cut = try #require(CompactionPolicy.cut(in: items))
      guard case .user = items[cut - 1], case .assistant = items[cut] else {
        Issue.record("cut at \(cut) of \(items.count)")
        return
      }
      let kept = items[cut...].count { if case .user = $0 { true } else { false } }
      #expect(kept == 2)
    }
    // While the last calls still run, the reply they belong to is kept as well.
    let running = Array(try Self.conversation(turns: 6).items.dropLast())
    #expect(CompactionPolicy.cut(in: running) == 5)
  }

  /// A reply that isn't sent can't open the kept part: the summary has to be followed by a reply.
  @Test func theCutSkipsRepliesThatAreNotSent() throws {
    let refused = try AssistantTurn(recording: Recording.start() + Recording.end("refusal"))
    var items = try Self.conversation(turns: 6).items
    items.insert(.assistant(refused), at: 8)
    items.insert(.user(UserTurn(content: [.instruction("x")])), at: 9)
    let cut = try #require(CompactionPolicy.cut(in: items))
    guard case .assistant(let turn) = items[cut] else {
      Issue.record("not a reply")
      return
    }
    #expect(turn.stopReason == .toolUse)
  }

  @Test func recordsSurviveTheirBytes() {
    let records: [HistoryRecord] = [
      .summary(content: Data(#"[{"type":"compaction"}]"#.utf8)),
      .pruned(messages: Data(#"{"role":"user"}"#.utf8), startsWithSummary: false),
      .pruned(messages: Data(#"{"role":"user"}"#.utf8), startsWithSummary: true),
    ]
    for record in records {
      #expect(HistoryRecord(record.data) == record)
      #expect((try? JSONValue(parsing: record.data)) != nil)
    }
    for damaged in ["", "[]", "{}", "{\"pruned\":[]}", "nonsense"] {
      #expect(HistoryRecord(Data(damaged.utf8)) == nil)
    }
  }
}
