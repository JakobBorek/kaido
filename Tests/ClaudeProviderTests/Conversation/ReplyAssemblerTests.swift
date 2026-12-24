import Foundation
import Testing
import WingsuitCore

@testable import ClaudeProvider

struct ReplyAssemblerTests {
  /// A short name for each event, so whole streams can be compared at a glance.
  static func names(_ events: [ModelStreamEvent]) -> [String] {
    events.map { event in
      switch event {
      case .started(let model): "started \(model)"
      case .thinking: "thinking"
      case .progress(let text): "progress \(text)"
      case .text(let text): "text \(text)"
      case .toolCallStarted(let id, let name): "began \(id) \(name)"
      case .toolCall(let call): "call \(call.id) \(call.name) \(call.inputText)"
      case .usage(let usage): "usage \(usage.promptTokens) \(usage.output)"
      case .finished(let turn): "finished \(turn.stopReason)"
      }
    }
  }

  private func assemble(_ text: String) throws -> (ReplyAssembler, [String]) {
    var reply = ReplyAssembler(model: "asked-for")
    var events: [ModelStreamEvent] = []
    for event in Recording.events(text) { events += try reply.ingest(event) }
    return (reply, Self.names(events))
  }

  private func raw(_ reply: ReplyAssembler) -> String {
    String(decoding: reply.rawContent, as: UTF8.self)
  }

  @Test func callsComeOutWhenTheirBlockStops() throws {
    let (reply, events) = try assemble(
      Recording.start() + Recording.thinking(0, signature: "s")
        + Recording.member(1, id: "a", "left_click", #"{"coordinate":[640,60]}"#)
        + Recording.tool(2, id: "b", "open_app", [#"{"name_or_bundle"#, #"_id":"Safari"}"#])
        + Recording.end("tool_use"))
    #expect(
      events == [
        "started claude-opus-5-6", "thinking", "thinking", "began a left_click",
        #"call a left_click {"coordinate":[640,60]}"#, "began b open_app",
        #"call b open_app {"name_or_bundle_id":"Safari"}"#,
      ])
    let turn = reply.turn()
    #expect(turn.providerID == "claude")
    #expect(turn.model == "claude-opus-5-6")
    #expect(turn.stopReason == .toolUse)
    #expect(turn.toolCalls.map(\.toolset) == ["computer", nil])
    #expect(
      turn.toolCalls[0].action
        == .success(.computer(.leftClick(at: ImagePoint(x: 640, y: 60), modifiers: []))))
    #expect(turn.toolCalls[1].action == .success(.openApp(name: "Safari")))
  }

  /// Thinking between calls, a redacted block, empty thinking, fields nobody knows yet: all of it goes
  /// back as it came, in its order.
  @Test func everythingIsKeptForTheNextRequest() throws {
    let signature = "Eq+/=\\\"é\u{2028}🧭"
    let input =
      #"{ "text" : "Z\u00fcrich 👩‍👩‍👧 \/ \"x\"", "n": 1.50, "big": 12345678901234567890, "b": 1, "a": 2 }"#
    let (reply, _) = try assemble(
      Recording.start() + Recording.thinking(0, signature: signature)
        + Recording.block(1, #"{"type":"redacted_thinking","data":"AbC/+="}"#)
        + Recording.block(
          2, #"{"type":"tool_use","id":"a","name":"say","input":{},"caller":{"type":"direct"}}"#,
          [#"{"type":"input_json_delta","partial_json":\#(Recording.quoted(input))}"#])
        + Recording.thinking(3, signature: "second")
        + Recording.block(4, #"{"type":"something_new","payload":[1,null,true]}"#)
        + Recording.end("tool_use"))
    let expected =
      #"[{"signature":\#(Recording.quoted(signature)),"thinking":"","type":"thinking"},"#
      + #"{"data":"AbC/+=","type":"redacted_thinking"},"#
      + #"{"caller":{"type":"direct"},"id":"a","input":\#(input),"name":"say","type":"tool_use"},"#
      + #"{"signature":"second","thinking":"","type":"thinking"},"#
      + #"{"payload":[1,null,true],"type":"something_new"}]"#
    #expect(Array(reply.rawContent) == Array(expected.utf8))
  }

  @Test func textPartsJoinToTheTurnsText() throws {
    let (reply, events) = try assemble(
      Recording.start() + Recording.text(0, "One", " two")
        + Recording.member(1, id: "a", "screenshot", "") + Recording.text(2, "three")
        + Recording.end("tool_use"))
    let parts = events.filter { $0.hasPrefix("text ") }.map { $0.dropFirst(5) }
    #expect(parts == ["One", " two", "\n\nthree"])
    #expect(reply.turn().text == parts.joined())
    // Tools without input send nothing or `{}`. Both mean the same.
    #expect(reply.turn().toolCalls[0].action == .success(.computer(.screenshot)))
    #expect(raw(reply).contains(#""input":{}"#))
  }

  /// Eager input that isn't JSON still becomes a call, so the loop can answer it the documented way.
  @Test func brokenInput() throws {
    let (reply, events) = try assemble(
      Recording.start() + Recording.tool(0, id: "a", "say", [#"{"text": "half"#])
        + Recording.end("max_tokens"))
    #expect(events.last == #"call a say {"text": "half"#)
    let call = reply.turn().toolCalls[0]
    #expect(call.action == .failure(.malformedJSON(#"{"text": "half"#)))
    #expect(
      ActionResult.failure(.malformedJSON(#"{"text": "half"#)).text
        == #"{"INVALID_JSON":"{\"text\": \"half"}"#)
    #expect(raw(reply) == #"[{"id":"a","input":{},"name":"say","type":"tool_use"}]"#)
    #expect(reply.turn().stopReason == .maxTokens)
  }

  /// Valid JSON that isn't an object can't be a tool input either.
  @Test(arguments: ["[1]", "null", #""text""#, "{} {}", "{", #"{"a":"\ud83d"}"#])
  func inputThatIsNoObject(_ input: String) {
    #expect(ReplyAssembler.validInput(input) == nil)
  }

  /// Foundation reads JSON the API would reject. Sent back as it is, it would make every later
  /// request fail, so it's written again.
  @Test func almostValidInputIsRepaired() throws {
    let input = ReplyAssembler.validInput(#"{"b":[1,2,], "a":"x",}"#)
    #expect(input.map { String(decoding: $0, as: UTF8.self) } == #"{"a":"x","b":[1,2]}"#)
  }

  /// A strict call can stay open for good. It must not run, and it must not go back.
  @Test func aCallThatNeverCloses() throws {
    let (reply, events) = try assemble(
      Recording.start() + Recording.thinking(0, signature: "s")
        + Recording.member(1, id: "a", "screenshot", "{}")
        + Recording.tool(2, id: "b", "open_app", [#"{"name_or"#], closes: false)
        + Recording.end("max_tokens"))
    #expect(!events.contains { $0.hasPrefix("call b") })
    #expect(reply.hasOpenCall)
    #expect(reply.turn().toolCalls.map(\.id) == ["a"])
    #expect(!raw(reply).contains("open_app"))
    #expect(raw(reply).contains(#""signature":"s""#))
  }

  /// What's left open at the end is only sent back when it's whole: text, and thinking with its
  /// signature.
  @Test func otherBlocksThatNeverClose() throws {
    let (reply, _) = try assemble(
      Recording.start()
        + Recording.block(0, #"{"type":"thinking","thinking":"","signature":""}"#, closes: false)
        + Recording.block(
          1, #"{"type":"text","text":""}"#, [#"{"type":"text_delta","text":"half a sen"}"#],
          closes: false) + Recording.end("max_tokens"))
    #expect(raw(reply) == #"[{"text":"half a sen","type":"text"}]"#)
    #expect(reply.turn().text == "half a sen")
  }

  /// The API sends empty text blocks but doesn't take them.
  @Test func emptyTextIsLeftOut() throws {
    let (reply, events) = try assemble(
      Recording.start() + Recording.text(0) + Recording.member(1, id: "a", "screenshot", "{}")
        + Recording.end("tool_use"))
    #expect(!events.contains { $0.hasPrefix("text") })
    #expect(
      raw(reply)
        == #"[{"id":"a","input":{},"name":"screenshot","toolset_name":"computer","type":"tool_use"}]"#
    )
  }

  @Test(arguments: [
    ("end_turn", StopReason.endTurn), ("tool_use", .toolUse), ("max_tokens", .maxTokens),
    ("stop_sequence", .stopSequence), ("pause_turn", .pauseTurn), ("compaction", .compaction),
    ("schema_enforcement_failed", .schemaEnforcementFailed),
    ("model_context_window_exceeded", .contextWindowExceeded), ("new_reason", .other("new_reason")),
    ("refusal", .refusal(category: nil, explanation: nil)),
  ])
  func stopReasons(_ name: String, _ reason: StopReason) throws {
    let (reply, _) = try assemble(Recording.start() + Recording.end(name))
    #expect(reply.turn().stopReason == reason)
  }

  @Test func aRefusalSaysWhy() throws {
    let (reply, _) = try assemble(
      Recording.start() + Recording.text(0, "I can")
        + Recording.end(
          "refusal",
          details: #"{"type":"refusal","category":"cyber","explanation":"Declined."}"#))
    #expect(
      reply.turn().stopReason == .refusal(category: "cyber", explanation: "Declined."))
  }

  @Test func signsOfLife() throws {
    let ping = "event: ping\ndata: {\"type\":\"ping\"}\n\n"
    let (_, events) = try assemble(
      Recording.start() + ping
        + Recording.block(0, #"{"type":"text","text":""}"#, closes: false) + ping
        + "event: brand_new\ndata: {\"type\":\"brand_new\"}\n\n")
    // Not while text is arriving: that's sign enough.
    #expect(events == ["started claude-opus-5-6", "thinking"])
  }

  /// Notes between calls arrive as thinking blocks with text, once they're asked for.
  @Test func progressNotes() throws {
    let (_, events) = try assemble(
      Recording.start()
        + Recording.block(
          0, #"{"type":"thinking","thinking":"","signature":""}"#,
          [
            #"{"type":"thinking_delta","thinking":"Opening the "}"#,
            #"{"type":"thinking_delta","thinking":"invoice. "}"#,
            #"{"type":"signature_delta","signature":"s"}"#,
          ]) + Recording.end("end_turn"))
    #expect(events.last == "progress Opening the invoice.")
  }

  /// Fast mode costs more, and the catalog finds its prices by the model's name.
  @Test func repliesInFastMode() throws {
    let (reply, events) = try assemble(
      Recording.start(usage: #"{"input_tokens":1,"output_tokens":1,"speed":"fast"}"#)
        + Recording.end("end_turn"))
    #expect(events == ["started claude-opus-5-6-fast"])
    #expect(reply.turn().model == "claude-opus-5-6-fast")
    #expect(ModelTraits(reply.turn().model) == ModelTraits("claude-opus-5-6"))
  }

  @Test func tokenCounts() throws {
    let (reply, _) = try assemble(
      Recording.start(
        usage:
          #"{"input_tokens":7,"cache_creation_input_tokens":300,"cache_read_input_tokens":1800,"#
          + #""cache_creation":{"ephemeral_5m_input_tokens":200,"ephemeral_1h_input_tokens":100},"#
          + #""output_tokens":2}"#) + Recording.end("end_turn", output: 503))
    #expect(
      reply.usage
        == TokenUsage(input: 7, output: 503, cacheRead: 1800, cacheWrite5m: 200, cacheWrite1h: 100))
  }

  /// A compaction reports zeros at the top and its real cost per iteration.
  @Test func tokenCountsPerIteration() {
    var meter = UsageMeter()
    meter.add(["input_tokens": 0, "output_tokens": 0])
    meter.add([
      "input_tokens": 0, "output_tokens": 0,
      "iterations": [
        [
          "type": "compaction", "input_tokens": 144, "output_tokens": 276,
          "cache_read_input_tokens": 90_000,
        ]
      ],
    ])
    #expect(meter.usage == TokenUsage(input: 144, output: 276, cacheRead: 90_000))
    // An older breakdown doesn't hide newer totals.
    meter.add(["output_tokens": 300])
    #expect(meter.usage.output == 300)
  }

  @Test func eachCallIsDeliveredOnce() throws {
    let stop = "event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n"
    let (reply, events) = try assemble(
      Recording.start() + Recording.member(0, id: "a", "left_mouse_down", "{}") + stop + stop)
    #expect(events.filter { $0.hasPrefix("call") }.count == 1)
    #expect(reply.calls.count == 1)
  }

  @Test(arguments: [
    #"{}"#, #" { "a" : [ ] , "b" : { "c" : [ 1 , -0.5e+10 , 0 , 1E-2 , true , false , null ] } } "#,
    #"{"a":"\"\\\/\b\f\n\r\t\u00e9\ud83e\udded 🧭"}"#, "[[],[[]]]", "-12.5", #""x""#,
  ])
  func strictlyValid(_ text: String) {
    #expect(StrictJSON.isValid(Data(text.utf8)))
    #expect((try? JSONValue(parsing: text)) != nil)
  }

  @Test(arguments: [
    "", " ", "{", "}", "[1,]", "[,1]", "[1 2]", #"{"a":1,}"#, #"{"a"}"#, #"{"a":}"#, #"{a:1}"#,
    #"{"a":1 "b":2}"#, #"{1:2}"#, "01", "1.", ".5", "+1", "1e", "-", "tru", "nul", "NaN", "'x'",
    #""\x""#, #""\u12""#, #""\u+123""#, #""\ud83e""#, #""\ud83e\u0041""#, #""\udded""#, "\"a\nb\"",
    #""open"#,
    "{} {}", "// no\n{}", String(repeating: "[", count: 500) + String(repeating: "]", count: 500),
  ])
  func notStrictlyValid(_ text: String) { #expect(!StrictJSON.isValid(Data(text.utf8))) }

  /// Events that make no sense mean the content can't be trusted, so the reply counts as broken.
  @Test(arguments: [
    Recording.start() + Recording.text(0) + Recording.text(0),
    Recording.start()
      + "event: content_block_delta\ndata: {\"index\":4,\"delta\":{\"type\":\"text_delta\",\"text\":\"x\"}}\n\n",
    Recording.start() + "event: content_block_stop\ndata: {\"index\":4}\n\n",
    Recording.start()
      + "event: content_block_start\ndata: {\"content_block\":{\"type\":\"text\"}}\n\n",
    Recording.start()
      + "event: error\ndata: {\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}\n\n",
  ])
  func nonsense(_ text: String) {
    #expect {
      _ = try assemble(text)
    } throws: { error in
      if case .streamInterrupted = error as? ProviderError { true } else { false }
    }
  }
}
