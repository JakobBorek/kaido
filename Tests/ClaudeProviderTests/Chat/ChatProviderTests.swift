import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

@Suite struct ChatProviderTests {
  private func answer(_ chunks: [String], done: Bool = true) -> [LoopbackServer.Step] {
    let body = chunks.map { "data: \($0)\n\n" }.joined() + (done ? "data: [DONE]\n\n" : "")
    let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"
    return [.send(Array((head + body).utf8)), .close]
  }
  private func refusal(_ status: String, _ body: String) -> [LoopbackServer.Step] {
    let text =
      "HTTP/1.1 \(status)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
    return [.send(Array(text.utf8)), .close]
  }
  private func provider(_ server: LoopbackServer, price: ModelPrice? = nil) throws
    -> ChatModelProvider
  {
    var retries = ReplyRetries()
    retries.sleep = { _ in }
    return ChatModelProvider(
      endpoint: CustomEndpoint(
        baseURL: try #require(URL(string: "http://127.0.0.1:\(server.port)/v1")), model: "m",
        price: price), key: "secret", retries: retries)
  }
  private func request(_ conversation: Conversation? = nil) -> ModelRequest {
    var first = Conversation()
    first.append(UserTurn(content: [.instruction("Tick the box"), .context("e1 checkbox Box")]))
    return ModelRequest(
      taskID: TaskID(), turn: 1, system: SystemPrompt(base: ""),
      conversation: conversation ?? first)
  }
  private func collect(_ provider: ChatModelProvider, _ request: ModelRequest) async throws
    -> [ModelStreamEvent]
  {
    var events: [ModelStreamEvent] = []
    for try await event in provider.stream(request) { events.append(event) }
    return events
  }

  private let twoCalls = [
    #"{"choices":[{"delta":{"role":"assistant","content":""}}]}"#,
    #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"left_click","arguments":""}}]}}]}"#,
    #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"coordinate\":"}}]}}]}"#,
    #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"[10,20]}"}}]}}]}"#,
    #"{"choices":[{"delta":{"tool_calls":[{"index":1,"id":"c2","type":"function","extra_content":{"google":{"thought_signature":"abc"}},"function":{"name":"task_done","arguments":"{\"summary\":\"Done.\"}"}}]}}]}"#,
    #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
    #"{"choices":[],"usage":{"prompt_tokens":1000,"completion_tokens":50,"prompt_tokens_details":{"cached_tokens":400}}}"#,
  ]

  @Test func callsArriveOneByOneAndGoBackUnchanged() async throws {
    let steps = answer(twoCalls)
    let server = try LoopbackServer { _ in steps }
    let provider = try provider(server, price: ModelPrice(input: 2, output: 10, cached: 0.2))
    let first = request()
    let events = try await collect(provider, first)

    var calls: [ToolCall] = []
    var turn: AssistantTurn?
    var usage: TokenUsage?
    for event in events {
      if case .toolCall(let call) = event { calls.append(call) }
      if case .finished(let result) = event { turn = result }
      if case .usage(let result) = event { usage = result }
    }
    #expect(
      calls.map(\.action) == [
        .success(.computer(.leftClick(at: ImagePoint(x: 10, y: 20), modifiers: []))),
        .success(.taskDone(summary: "Done.")),
      ])
    #expect(calls.first?.toolset == "computer" && calls.last?.toolset == nil)
    #expect(usage == TokenUsage(input: 600, output: 50, cacheRead: 400))
    #expect(
      abs(provider.cost(of: usage!, model: "m") - (600 * 2 + 50 * 10 + 400 * 0.2) / 1e6) < 1e-12)

    let sent = try JSONValue(parsing: try #require(server.requests.first).body)
    #expect(server.requests.first?.path == "/v1/chat/completions")
    #expect(server.requests.first?.headers["authorization"] == "Bearer secret")
    #expect(sent["stream"] == true && sent["model"] == "m")
    let names = sent["tools"]?.arrayValue?.compactMap { $0["function"]?["name"]?.stringValue } ?? []
    #expect(
      names.contains("left_click") && names.contains("ax_press") && Set(names).count == names.count)

    // The next request answers every call and starts with exactly the same messages.
    var conversation = first.conversation
    conversation.append(try #require(turn))
    conversation.append(
      UserTurn(
        results: [ToolResult(callID: "c1", toolset: "computer", result: .text("Clicked."))],
        content: []))
    _ = try await collect(provider, request(conversation))
    let next = try JSONValue(parsing: try #require(server.requests.last).body)
    let (before, after) = (
      try #require(sent["messages"]?.arrayValue), try #require(next["messages"]?.arrayValue)
    )
    #expect(Array(after.prefix(before.count)) == before)
    let own = after[before.count]
    #expect(
      own["tool_calls"]?[1]?["extra_content"]?["google"]?["thought_signature"] == "abc",
      "Without its signature the service refuses the call")
    #expect(after[before.count + 1]["tool_call_id"] == "c1")
    #expect(after[before.count + 1]["content"] == "Clicked.")
    #expect(after[before.count + 2]["tool_call_id"] == "c2")
  }

  @Test func theScreenIsMarkedAsDataAndTheUsersWordsComeLast() throws {
    let messages = ChatMessages.all(for: request())
    let parts = try #require(messages.last?["content"]?.arrayValue)
    #expect(parts.first?["text"]?.stringValue?.hasPrefix("<screen_data_") == true)
    #expect(parts.last?["text"] == "Tick the box")
  }

  @Test func everyFunctionIsOneTheAppCanRun() throws {
    for function in ComputerFunctions.all {
      let name = try #require(function["function"]?["name"]?.stringValue)
      #expect(ComputerAction.allNames.contains(name))
    }
  }

  @Test func aServiceThatDoesNotKnowAFieldIsAskedWithoutIt() async throws {
    let good = answer(twoCalls)
    let complaints = [
      refusal("400 Bad Request", #"{"error":{"message":"Unknown field reasoning_effort"}}"#),
      refusal(
        "400 Bad Request", #"[{"error":{"message":"max_completion_tokens is not supported"}}]"#),
    ]
    let server = try LoopbackServer { $0.number <= 2 ? complaints[$0.number - 1] : good }
    let provider = try provider(server)
    #expect(try await collect(provider, request()).count > 3)
    let last = try JSONValue(parsing: try #require(server.requests.last).body)
    #expect(last["reasoning_effort"] == nil && last["max_completion_tokens"] == nil)
    #expect(last["max_tokens"] == 8192)
    // It remembers.
    _ = try await collect(provider, request())
    #expect(server.requests.count == 4)
  }

  @Test(arguments: [
    ("401 Unauthorized", "{}", ProviderError.invalidCredential),
    ("402 Payment Required", #"{"error":{"message":"No credits"}}"#, .billing("No credits")),
    (
      "429 Too Many", #"{"error":{"message":"You exceeded your quota"}}"#,
      .billing("You exceeded your quota")
    ),
    ("400 Bad Request", #"{"error":{"message":"maximum context length is 1"}}"#, .contextTooLong),
    (
      "404 Not Found", #"{"error":{"message":"No endpoints that support image input"}}"#,
      .modelUnavailable("can't see the screen, so it")
    ),
  ])
  func explainsRefusals(_ status: String, _ body: String, _ error: ProviderError) async throws {
    let steps = refusal(status, body)
    let server = try LoopbackServer { _ in steps }
    let provider = try provider(server)
    await #expect(throws: error) { _ = try await collect(provider, request()) }
    #expect(server.requests.count == 1)
  }

  @Test func neverRepeatsWhatMayHaveRun() async throws {
    let broken = answer(Array(twoCalls.prefix(5)), done: false)
    let server = try LoopbackServer { _ in broken }
    await #expect(throws: ProviderError.streamInterrupted("The connection broke off.")) {
      _ = try await collect(try provider(server), request())
    }
    #expect(server.requests.count == 1)
  }

  @Test func whatIsNotReportedIsEstimatedForTheLimits() async throws {
    let silent = answer([#"{"choices":[{"delta":{"content":"Hello"},"finish_reason":"stop"}]}"#])
    let server = try LoopbackServer { _ in silent }
    var spent = TokenUsage()
    for event in try await collect(try provider(server), request()) {
      if case .usage(let usage) = event { spent = usage }
    }
    #expect(spent.input > 1000 && spent.output > 0)
  }

  @Test func neverGoesUnencryptedOrWithSomebodyElsesKey() throws {
    let secrets = InMemorySecretStore()
    let openAI = try #require(URL(string: "https://api.openai.com/v1"))
    try secrets.save(BoundKey.pack("k", for: openAI), as: .customEndpointKey)
    _ = try ChatModelProvider(
      endpoint: CustomEndpoint(baseURL: openAI, model: "m"), secrets: secrets)
    for (address, error) in [
      ("https://api.x.ai/v1", ProviderError.missingCredential),
      ("http://api.openai.com/v1", .badRequest("The address isn't secure.")),
    ] {
      let endpoint = CustomEndpoint(baseURL: try #require(URL(string: address)), model: "m")
      #expect(throws: error) { try ChatModelProvider(endpoint: endpoint, secrets: secrets) }
    }
  }
}
