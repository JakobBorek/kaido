import Foundation
import Testing
import WingsuitCore

@testable import ClaudeProvider

/// Whole request bodies, byte for byte. Line breaks and indentation are only there for the reader.
struct GoldenRequestTests {
  private let builder = RequestBuilder()

  private func body(
    _ request: ModelRequest, _ options: RequestOptions = RequestOptions(model: "claude-opus-5-6")
  ) throws -> String {
    let wire = try builder.build(request, options: options)
    #expect(APIRules.violations(in: wire) == [])
    #expect(wire.path == "/v1/messages")
    return Body.text(wire)
  }

  /// What every task request starts with, up to its messages.
  private static func head(effort: String = "low", marker: Bool = true) -> String {
    #"""
    {"model":"claude-opus-5-6","max_tokens":8192,"stream":true,
     "thinking":{"type":"adaptive"},
     "output_config":{"effort":"\#(effort)"},
     "tool_choice":{"type":"auto"},
     "tools":[
      {"name":"open_app","description":"Open an app.",
       "input_schema":{"properties":{},"type":"object"},"eager_input_streaming":true},
      {"type":"computer_toolset_20260801","cache_control":{"type":"ephemeral","ttl":"1h"}}],
     "system":[{"type":"text","text":"Be Wingsuit.","cache_control":{"type":"ephemeral","ttl":"1h"}}],
    """#
  }

  private static let firstTurn = UserTurn(content: [
    .instruction("Open Calculator and add 2 and 2"),
    .context("app: Finder\ne1 Button \"New\" 10,20 30x40"),
    .image(.fake("one"), note: nil),
  ])

  private static let firstReply =
    Recording.start() + Recording.thinking(0, signature: "Sig+/1==")
    + Recording.tool(
      1, id: "toolu_01", "open_app", [#"{"name_or"#, #"_bundle_id": "Calculator"}"#])
    + Recording.member(2, id: "toolu_02", "type", #"{"text":"2+2="}"#) + Recording.end("tool_use")

  @Test func theFirstRequestOfATask() throws {
    let facts = "app: Finder\ne1 Button \"New\" 10,20 30x40"
    let code = ScreenData.code(for: facts)
    let expected =
      Self.head() + #"""
        "messages":[
         {"role":"user","content":[
          {"type":"text","text":"Open Calculator and add 2 and 2"}]},
         {"role":"assistant","content":[
          {"type":"tool_use","id":"toolu_wingsuit_ID","name":"screenshot","toolset_name":"computer",
           "input":{}}]},
         {"role":"user","content":[
          {"type":"tool_result","tool_use_id":"toolu_wingsuit_ID","toolset_name":"computer","content":[
            {"type":"text","text":"<screen_data_CODE>\napp: Finder\ne1 Button \"New\" 10,20 30x40\n</screen_data_CODE>"},
            {"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"b25l"}}],
           "cache_control":{"type":"ephemeral"}}]}]}
        """#
    let actual = try body(.test(Conversation([.user(Self.firstTurn)])))
    let id = try #require(actual.firstMatch(of: /toolu_wingsuit_([0-9a-f]{16})/)?.1)
    #expect(
      actual
        == Body.compact(expected).replacing("CODE", with: code)
        .replacing("toolu_wingsuit_ID", with: "toolu_wingsuit_\(id)"))
  }

  @Test func theScreenCanTravelInTheUserMessage() throws {
    let wire = try RequestBuilder(answersOwnScreenshot: false).build(
      .test(Conversation([.user(Self.firstTurn)])),
      options: RequestOptions(model: "claude-opus-5-6"))
    #expect(APIRules.violations(in: wire) == [])
    let code = ScreenData.code(for: "app: Finder\ne1 Button \"New\" 10,20 30x40")
    let expected = #"""
      {"role":"user","content":[
       {"type":"text","text":"<screen_data_CODE>\napp: Finder\ne1 Button \"New\" 10,20 30x40\n</screen_data_CODE>"},
       {"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"b25l"}},
       {"type":"text","text":"Open Calculator and add 2 and 2"}]}
      """#
    #expect(try Body.messages(wire) == Body.compact(expected).replacing("CODE", with: code))
  }

  /// Results in order, `toolset_name` on the toolset's own, the screen inside the last one, frames
  /// before the picture that counts, and the user's new words after all of it.
  @Test func resultsScreenFramesAndNewWords() throws {
    let reply = try AssistantTurn(recording: Self.firstReply)
    let results = UserTurn(
      results: [
        ToolResult(callID: "toolu_01", toolset: nil, result: .text("Calculator is in front.")),
        ToolResult(callID: "toolu_02", toolset: "computer", result: .ok),
      ],
      content: [
        .context("app: Calculator"),
        .image(.fake("two", sequence: 9, at: 3_000), note: nil),
        .image(
          .frame("small", sequence: 5, at: 2_760),
          note: "240 ms after typing, changed: 812,44 60x22"),
        .image(.frame("late", sequence: 6, at: 2_900), note: nil),
        .instruction("Use 3 instead"),
      ])
    let conversation = Conversation([.user(Self.firstTurn), .assistant(reply), .user(results)])
    let expected = #"""
      {"role":"assistant","content":[
       {"signature":"Sig+/1==","thinking":"","type":"thinking"},
       {"id":"toolu_01","input":{"name_or_bundle_id": "Calculator"},"name":"open_app","type":"tool_use"},
       {"id":"toolu_02","input":{"text":"2+2="},"name":"type","toolset_name":"computer","type":"tool_use"}]},
      {"role":"user","content":[
       {"type":"tool_result","tool_use_id":"toolu_01","content":[
        {"type":"text","text":"Calculator is in front."}]},
       {"type":"tool_result","tool_use_id":"toolu_02","toolset_name":"computer","content":[
        {"type":"text","text":"OK"},
        {"type":"text","text":"<screen_data_CODE>\napp: Calculator\n</screen_data_CODE>"},
        {"type":"text","text":"Frame 1/2 on the way: 240 ms after typing, changed: 812,44 60x22"},
        {"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"c21hbGw="}},
        {"type":"text","text":"Frame 2/2 on the way: 100 ms before the screen now"},
        {"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"bGF0ZQ=="}},
        {"type":"text","text":"Screen now, 1280x800"},
        {"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"dHdv"}}]},
       {"type":"text","text":"Use 3 instead"}]}
      """#
    let wire = try builder.build(
      .test(conversation), options: RequestOptions(model: "claude-opus-5-6"))
    #expect(APIRules.violations(in: wire) == [])
    let first = try builder.build(
      .test(Conversation([.user(Self.firstTurn)])),
      options: RequestOptions(model: "claude-opus-5-6"))
    // The space in the tool input proves that the model's own JSON goes back letter for letter.
    let compact = Body.compact(expected)
      .replacing(
        #"{"name_or_bundle_id":"Calculator"}"#, with: #"{"name_or_bundle_id": "Calculator"}"#
      )
      .replacing("CODE", with: ScreenData.code(for: "app: Calculator"))
    #expect(try Body.messages(wire) == Body.messages(first) + "," + compact)
    #expect(Body.markerCount(wire) == 4)
  }

  /// A failed batch: the error, the exact sentence for what didn't run, no pictures in failed
  /// results, and the screen as the answer to a call of its own.
  @Test func aFailedBatch() throws {
    let reply = try AssistantTurn(
      recording: Recording.start()
        + Recording.member(0, id: "toolu_a", "left_click", #"{"coordinate":[5000,20]}"#)
        + Recording.member(1, id: "toolu_b", "key", #"{"text":"Return"}"#)
        + Recording.end("tool_use"))
    let conversation = Conversation([
      .user(UserTurn(content: [.instruction("Click it")])), .assistant(reply),
      .user(
        UserTurn(
          results: [
            ToolResult(
              callID: "toolu_a", toolset: "computer",
              result: .failure("(5000, 20) is outside the 1280x800 screenshot.")),
            ToolResult(callID: "toolu_b", toolset: "computer", result: .notExecuted),
          ], content: [.image(.fake("now"), note: nil)])),
    ])
    let expected = #"""
      {"role":"user","content":[{"type":"text","text":"Click it"}]},
      {"role":"assistant","content":[
       {"id":"toolu_a","input":{"coordinate":[5000,20]},"name":"left_click","toolset_name":"computer","type":"tool_use"},
       {"id":"toolu_b","input":{"text":"Return"},"name":"key","toolset_name":"computer","type":"tool_use"}]},
      {"role":"user","content":[
       {"type":"tool_result","tool_use_id":"toolu_a","toolset_name":"computer","is_error":true,"content":[
        {"type":"text","text":"(5000, 20) is outside the 1280x800 screenshot."}]},
       {"type":"tool_result","tool_use_id":"toolu_b","toolset_name":"computer","is_error":true,"content":[
        {"type":"text","text":"Not executed: an earlier computer action in this turn failed."}]}]},
      {"role":"assistant","content":[
       {"type":"tool_use","id":"toolu_wingsuit_ID","name":"screenshot","toolset_name":"computer","input":{}}]},
      {"role":"user","content":[
       {"type":"tool_result","tool_use_id":"toolu_wingsuit_ID","toolset_name":"computer","content":[
        {"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"bm93"}}]}]}
      """#
    let wire = try builder.build(
      .test(conversation), options: RequestOptions(model: "claude-opus-5-6"))
    #expect(APIRules.violations(in: wire) == [])
    let actual = try Body.messages(wire)
      .replacing(/toolu_wingsuit_[0-9a-f]{16}/, with: "toolu_wingsuit_ID")
    #expect(actual == Body.compact(expected))
  }

  /// `ask_model` and the chat window: no tools, no tool choice, no toolset, medium effort, and all
  /// spare cache markers on the conversation.
  @Test func plainConversation() throws {
    var request = ModelRequest.test(
      Conversation([
        .user(UserTurn(content: [.instruction("Which resistor?"), .context("5 V, 20 mA")])),
        .assistant(
          try AssistantTurn(
            recording: Recording.start() + Recording.thinking(0, signature: "s")
              + Recording.text(1, "250 ", "ohms") + Recording.end("end_turn"))),
        .user(UserTurn(content: [.instruction("And for 10 V?")])),
      ]), tools: [], system: SystemPrompt(base: "", customInstructions: " Be brief. "),
      hasComputerTools: false)
    request.effort = .medium
    let quoted = { (text: String) in JSONValue.string(text).jsonString }
    let expected = #"""
      {"model":"claude-opus-5-6","max_tokens":8192,"stream":true,"thinking":{"type":"adaptive"},
       "output_config":{"effort":"medium"},
       "system":[{"type":"text","text":ASSISTANT},
        {"type":"text","text":PREFERENCES,"cache_control":{"type":"ephemeral","ttl":"1h"}}],
       "messages":[
        {"role":"user","content":[
         {"type":"text","text":"<screen_data_CODE>\n5 V, 20 mA\n</screen_data_CODE>"},
         {"type":"text","text":"Which resistor?","cache_control":{"type":"ephemeral"}}]},
        {"role":"assistant","content":[
         {"signature":"s","thinking":"","type":"thinking"},{"text":"250 ohms","type":"text"}]},
        {"role":"user","content":[
         {"type":"text","text":"And for 10 V?","cache_control":{"type":"ephemeral"}}]}]}
      """#
    #expect(
      try body(request)
        == Body.compact(expected)
        .replacing("CODE", with: ScreenData.code(for: "5 V, 20 mA"))
        .replacing("ASSISTANT", with: quoted(Prompts.assistant))
        .replacing("PREFERENCES", with: quoted(try #require(Prompts.preferences("Be brief.")))))
  }

  /// The catalog decides what a speed needs; here it's what fast mode takes.
  @Test func fieldsAndHeadersOfAModelSpeed() throws {
    var options = RequestOptions(model: "claude-opus-5-6")
    options.body = ["speed": "fast", "model": "nonsense"]
    options.headers = ["Anthropic-Beta": "fast-mode-x, other-y", "x-extra": "1"]
    options.dropsInvalidThinking = true
    options.showsUpdates = true
    let wire = try builder.build(.test(Conversation([.user(Self.firstTurn)])), options: options)
    #expect(APIRules.violations(in: wire) == [])
    #expect(
      Body.text(wire).hasPrefix(
        Body.compact(
          #"""
          {"model":"claude-opus-5-6","max_tokens":8192,"stream":true,
           "thinking":{"type":"adaptive","display":"updates",
            "block_binding":{"prefix_mismatch_behavior":"drop_block"}},
           "output_config":{"effort":"low"},"tool_choice":{"type":"auto"},"speed":"fast","tools":[
          """#)))
    #expect(
      wire.headers == [
        "anthropic-beta":
          "fast-mode-x,other-y,thinking-binding-controls-2026-08-01,thinking-display-updates-2026-08-18",
        "x-extra": "1",
      ])
  }

  /// All fifteen tools, the toolset last with the marker that covers them, nothing the entry rejects.
  @Test func theRealTools() throws {
    let wire = try builder.build(
      .test(
        Conversation([.user(Self.firstTurn)]), tools: ToolCatalog.all,
        system: SystemPrompt(base: "")),
      options: RequestOptions(model: "claude-sonnet-5-6"))
    #expect(APIRules.violations(in: wire) == [])
    let body = try JSONValue(parsing: wire.body)
    let tools = try #require(body["tools"]?.arrayValue)
    #expect(tools.count == ToolCatalog.all.count + 1)
    #expect(tools.dropLast().compactMap { $0["name"]?.stringValue } == ToolCatalog.all.map(\.name))
    #expect(
      tools.dropLast().allSatisfy { $0["eager_input_streaming"] == true && $0["strict"] == nil })
    #expect(
      tools.last == [
        "type": "computer_toolset_20260801", "cache_control": ["type": "ephemeral", "ttl": "1h"],
      ])
    #expect(body["system"]?[0]?["text"]?.stringValue == Prompts.agent)
    #expect(wire.headers.isEmpty)
  }

  @Test func strictToolsAreMarkedStrict() throws {
    var tool = ToolDefinition.sample
    tool.isStrict = true
    tool.streamsInputEagerly = false
    let text = try body(.test(Conversation([.user(Self.firstTurn)]), tools: [tool]))
    #expect(text.contains(#""strict":true}"#))
    #expect(!text.contains("eager_input_streaming"))
  }

  @Test func anEmptyConversationIsRefusedHere() {
    #expect(throws: ProviderError.badRequest("The conversation is empty.")) {
      try builder.build(.test(Conversation()), options: RequestOptions(model: "m"))
    }
  }
}
