import Foundation
import Security
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

@Suite struct ChatGPTAccountTests {
  /// Stands in for OpenAI: a real key signs, everything else is made up.
  private final class Service: @unchecked Sendable {
    struct State {
      var nonce = ""
      var scope = "openid email chatgpt.tokens.use.direct"
      var audience = "oaiapp_test"
      var subject = "user-1"
      var isForged = false
      var refreshStatus = 200
      var sent: [(url: String, fields: [String: String])] = []
    }
    let state = Locked<State>(State())
    private let pair: (SecKey, SecKey)

    init() throws {
      func key() throws -> SecKey {
        try #require(
          SecKeyCreateRandomKey(
            [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)
        )
      }
      pair = (try key(), try key())
    }

    func answer(_ request: URLRequest) throws -> (Data, Int) {
      let url = request.url!.absoluteString
      if url.hasSuffix("jwks.json") {
        let key = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(pair.0)!, nil)! as Data
        let modulus = key.dropFirst(9).prefix(256)
        return (
          Data(
            #"{"keys":[{"kid":"k","kty":"RSA","n":"\#(Data(modulus).base64URL)","e":"AQAB"}]}"#.utf8
          ), 200
        )
      }
      if url.hasSuffix("/models") {
        #expect(
          request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer access") == true)
        return (
          Data(
            #"{"models":[{"slug":"gpt-6.3-astra","display_name":"Astra","visibility":"list"},{"slug":"gpt-6.2-sol","display_name":"Sol","visibility":"list"},{"slug":"gpt-6.1-terra","display_name":"Terra","visibility":"list","input_modalities":["text","image"]},{"slug":"words-only","visibility":"list","input_modalities":["text"]},{"slug":"secret","visibility":"hide"}]}"#
              .utf8), 200
        )
      }
      let parts = URLComponents(
        string: "?" + String(decoding: request.httpBody ?? Data(), as: UTF8.self))
      let fields = Dictionary(
        uniqueKeysWithValues: (parts?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
      state.update { $0.sent.append((url, fields)) }
      let state = state.value
      if url.hasSuffix("/revoke") { return (Data(), 200) }
      if fields["grant_type"] == "refresh_token" {
        guard state.refreshStatus == 200 else {
          return (Data(#"{"error":"invalid_grant"}"#.utf8), state.refreshStatus)
        }
        let count = state.sent.count { $0.fields["grant_type"] == "refresh_token" }
        return (
          Data(
            #"{"access_token":"access-new\#(count)","refresh_token":"refresh-new\#(count)","expires_in":3600}"#
              .utf8), 200
        )
      }
      let head = Data(#"{"alg":"RS256","kid":"k"}"#.utf8).base64URL
      let claims = Data(
        #"{"iss":"https://auth.openai.com","aud":"\#(state.audience)","sub":"\#(state.subject)","email":"alex@example.com","nonce":"\#(state.nonce)","exp":\#(Int(Date().timeIntervalSince1970) + 600)}"#
          .utf8
      ).base64URL
      let signature =
        SecKeyCreateSignature(
          state.isForged ? pair.1 : pair.0, .rsaSignatureMessagePKCS1v15SHA256,
          Data("\(head).\(claims)".utf8) as CFData, nil)! as Data
      return (
        Data(
          #"{"access_token":"access-1","refresh_token":"refresh-1","id_token":"\#(head).\#(claims).\#(signature.base64URL)","expires_in":3600,"scope":"\#(state.scope)"}"#
            .utf8), 200
      )
    }
  }

  private let file = FileManager.default.temporaryDirectory.appending(path: "plan-\(UUID()).json")

  private func account(_ service: Service) -> ChatGPTAccount {
    ChatGPTAccount(file: file) { try service.answer($0) }
  }

  /// Does what the browser does after the user agreed.
  private func browser(
    _ service: Service,
    answering answer: [String: String] = ["code": "c", "client_id": "oaiapp_test"],
    opened: Locked<[String: String]> = Locked([:])
  ) -> @Sendable (URL) -> Void {
    { url in
      let asked = Dictionary(
        uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
          ?? [])
          .map { ($0.name, $0.value ?? "") })
      opened.update { $0 = asked }
      service.state.update { $0.nonce = asked["nonce"] ?? "" }
      Task {
        func visit(_ fields: [String: String]) async -> Int? {
          var parts = URLComponents(string: asked["redirect_uri"] ?? "")!
          parts.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
          let reply = try? await URLSession.shared.data(from: parts.url!)
          return (reply?.1 as? HTTPURLResponse)?.statusCode
        }
        // Another program knocks first.
        #expect(await visit(["code": "evil", "state": "guess"]) == 404)
        #expect(await visit(answer.merging(["state": asked["state"] ?? ""]) { $1 }) == 200)
      }
    }
  }

  @Test(.timeLimit(.minutes(1))) func signsInOnceAndStaysSignedIn() async throws {
    let service = try Service()
    let opened = Locked<[String: String]>([:])
    let account = account(service)
    #expect(await account.current() == nil)
    let result = try await account.signIn(opening: browser(service, opened: opened))
    #expect(result == PlanSignIn(email: "alex@example.com", isFirst: true))

    let asked = opened.value
    #expect(asked["client_id"] == "dynamic_agent_client" && asked["agent_name_hint"] == "Kaido")
    #expect(asked["redirect_uri"]?.hasPrefix("http://127.0.0.1:") == true)
    #expect(asked["scope"]?.contains("chatgpt.tokens.use.direct") == true)
    let sent = try #require(service.state.value.sent.first?.fields)
    #expect(sent["client_id"] == "oaiapp_test" && sent["code"] == "c")
    #expect(sent["redirect_uri"] == asked["redirect_uri"])
    #expect(try #require(sent["code_verifier"]).count >= 43)
    #expect(asked["code_challenge"] != sent["code_verifier"])

    // Nobody else on this Mac can read it, and the next start knows it.
    let mode =
      try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    let again = self.account(service)
    #expect(await again.current() == "alex@example.com")
    #expect(try await again.token() == "access-1")
    #expect(
      try await again.models().map(\.id) == ["gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.3-astra"])

    // The second time it's the same app to OpenAI.
    let second = try await again.signIn(opening: browser(service, opened: opened))
    #expect(!second.isFirst && opened.value["client_id"] == "oaiapp_test")
    #expect(opened.value["agent_name_hint"] == nil && opened.value["id_token_hint"] != nil)
    #expect(opened.value["ext_agent_host_id"] == asked["ext_agent_host_id"])

    await again.signOut()
    #expect(await again.current() == nil)
    #expect(service.state.value.sent.last?.url.hasSuffix("/revoke") == true)
    #expect(try !String(contentsOf: file, encoding: .utf8).contains("refresh-1"))
    await #expect(throws: ProviderError.missingCredential) { try await again.token() }
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["forged", "audience", "denied", "scope"])
  func refusesWhatDoesNotFit(_ flaw: String) async throws {
    let service = try Service()
    let account = account(service)
    service.state.update {
      if flaw == "forged" { $0.isForged = true }
      if flaw == "audience" { $0.audience = "someone-else" }
      if flaw == "scope" { $0.scope = "openid email" }
    }
    let browser =
      flaw == "denied"
      ? browser(service, answering: ["error": "access_denied"]) : browser(service)
    await #expect(throws: ProviderError.self) { try await account.signIn(opening: browser) }
    #expect(await account.current() == nil)
  }

  @Test func renewsOnceForEverybodyWhoAsks() async throws {
    let service = try Service()
    var record = ChatGPTAccount.Record.new()
    (record.clientID, record.refreshToken, record.accessToken) = ("oaiapp_test", "refresh-1", "old")
    try JSONEncoder().encode(record).write(to: file)
    let account = account(service)
    let tokens = try await withThrowingTaskGroup(of: String.self) { group in
      for _ in 0..<8 { group.addTask { try await account.token() } }
      return try await group.reduce(into: Set()) { $0.insert($1) }
    }
    #expect(tokens == ["access-new1"])
    #expect(service.state.value.sent.map { $0.fields["refresh_token"] } == ["refresh-1"])
    #expect(try String(contentsOf: file, encoding: .utf8).contains("refresh-new1"))
  }

  @Test func aRevokedSignInIsOver() async throws {
    let service = try Service()
    service.state.update { $0.refreshStatus = 400 }
    var record = ChatGPTAccount.Record.new()
    (record.clientID, record.refreshToken) = ("oaiapp_test", "refresh-1")
    try JSONEncoder().encode(record).write(to: file)
    let account = account(service)
    await #expect(throws: ProviderError.invalidCredential) { try await account.token() }
    #expect(await account.current() == nil)
  }

  // MARK: Requests

  private func provider(_ server: LoopbackServer) throws -> ChatModelProvider {
    var record = ChatGPTAccount.Record.new()
    (record.clientID, record.refreshToken, record.accessToken) = ("oaiapp_test", "r", "access-1")
    record.expiresAt = .now + 3600
    try JSONEncoder().encode(record).write(to: file)
    let account = ChatGPTAccount(file: file) { _ in throw ProviderError.network("") }
    return ChatModelProvider(
      endpoint: CustomEndpoint(
        baseURL: try #require(URL(string: "http://127.0.0.1:\(server.port)/v1")),
        model: "gpt-6.1-terra", usesPlan: true), account: account)
  }

  private func reply(_ events: [String]) -> [LoopbackServer.Step] {
    let body = events.map { "event: x\ndata: \($0)\n\n" }.joined()
    let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"
    return [.send(Array((head + body).utf8)), .close]
  }

  private func request(_ conversation: Conversation) -> ModelRequest {
    ModelRequest(
      taskID: TaskID(), turn: 1, system: SystemPrompt(base: "Be quick."), conversation: conversation
    )
  }

  @Test func worksTheMacWithThePlan() async throws {
    let steps = reply([
      #"{"type":"response.created","response":{}}"#,
      #"{"type":"response.output_item.done","output_index":0,"item":{"type":"reasoning","id":"rs_1","summary":[],"encrypted_content":"sealed"}}"#,
      #"{"type":"response.output_text.delta","output_index":1,"delta":"On it."}"#,
      #"{"type":"response.output_item.added","output_index":2,"item":{"type":"function_call","call_id":"c1","name":"left_click","arguments":""}}"#,
      #"{"type":"response.function_call_arguments.delta","output_index":2,"delta":"{\"coordinate\":"}"#,
      #"{"type":"response.function_call_arguments.delta","output_index":2,"delta":"[10,20]}"}"#,
      #"{"type":"response.output_item.done","output_index":2,"item":{"type":"function_call","call_id":"c1"}}"#,
      #"{"type":"response.completed","response":{"output":[{"type":"function_call"}],"usage":{"input_tokens":1000,"output_tokens":50,"input_tokens_details":{"cached_tokens":400}}}}"#,
    ])
    let bodies = Locked<[Data]>([])
    let server = try LoopbackServer { request in
      bodies.update { $0.append(request.body) }
      #expect(request.path == "/v1/responses")
      #expect(request.headers["authorization"] == "Bearer access-1")
      return steps
    }
    let provider = try provider(server)
    #expect(!provider.descriptor.isMetered)
    var conversation = Conversation()
    conversation.append(UserTurn(content: [.instruction("Tick the box")]))
    var (calls, turn, usage) = ([ToolCall](), AssistantTurn?.none, TokenUsage?.none)
    for try await event in provider.stream(request(conversation)) {
      if case .toolCall(let call) = event { calls.append(call) }
      if case .finished(let result) = event { turn = result }
      if case .usage(let result) = event { usage = result }
    }
    #expect(calls.count == 1)
    #expect(usage == TokenUsage(input: 600, output: 50, cacheRead: 400))
    let first = try JSONValue(parsing: try #require(bodies.value.first))
    #expect(first["store"] == false && first["stream"] == true)
    #expect(first["instructions"]?.stringValue?.contains("Be quick.") == true)
    #expect(first["tools"]?[0]?["type"] == "namespace")
    #expect(first["tools"]?[0]?["tools"]?[0]?["name"] == "do_in_order")
    // Fields this way of paying doesn't take.
    for field in [
      "max_output_tokens", "max_completion_tokens", "messages", "stream_options", "user",
    ] {
      #expect(first[field] == nil)
    }

    // What it thought and did goes back with the next request.
    conversation.append(try #require(turn))
    conversation.append(UserTurn(content: [.instruction("And now?")]))
    for try await _ in provider.stream(request(conversation)) {}
    let input = try #require(try JSONValue(parsing: bodies.value[1])["input"]?.arrayValue)
    let kinds = input.compactMap { $0["type"]?.stringValue }
    #expect(Array(kinds.prefix(4)) == ["message", "reasoning", "message", "function_call"])
    #expect(input[1]["encrypted_content"] == "sealed")
    #expect(input[3]["namespace"] == "mac" && input[3]["call_id"] == "c1")
  }

  /// One list of steps arrives in pieces that break anywhere. Outside it's three calls, and it goes back as one.
  @Test func aListOfStepsBecomesCalls() async throws {
    let steps =
      #"{"steps":[{"name":"ax_set_value","arguments":{"element":"e1","value":"a \"}]{\" b"}},{"name":"left_click","arguments":{"coordinate":[1,2]}},{"name":"task_done","arguments":{"summary":"Done."}}]}"#
    var events = [
      #"{"type":"response.output_item.added","output_index":0,"item":{"type":"function_call","call_id":"c1","name":"do_in_order","arguments":""}}"#
    ]
    let letters = Array(steps)
    for start in stride(from: 0, to: letters.count, by: 7) {
      let piece = String(letters[start..<min(start + 7, letters.count)])
      let event = JSONValue.object([
        "type": "response.function_call_arguments.delta", "output_index": 0,
        "delta": .string(piece),
      ])
      events.append(String(decoding: event.serialized(), as: UTF8.self))
    }
    events += [
      #"{"type":"response.output_item.done","output_index":0,"item":{"type":"function_call","call_id":"c1","name":"do_in_order"}}"#,
      #"{"type":"response.completed","response":{"output":[{"type":"function_call"}]}}"#,
    ]
    let answer = reply(events)
    let bodies = Locked<[Data]>([])
    let server = try LoopbackServer { request in
      bodies.update { $0.append(request.body) }
      return answer
    }
    let provider = try provider(server)
    var conversation = Conversation()
    conversation.append(UserTurn(content: [.instruction("Do it")]))
    var (calls, turn) = ([ToolCall](), AssistantTurn?.none)
    for try await event in provider.stream(request(conversation)) {
      if case .toolCall(let call) = event { calls.append(call) }
      if case .finished(let result) = event { turn = result }
    }
    #expect(calls.map(\.name) == ["ax_set_value", "left_click", "task_done"])
    #expect(calls.map(\.id) == ["c1#0", "c1#1", "c1#2"])
    #expect(try JSONValue(parsing: Data(calls[0].inputText.utf8))["value"] == #"a "}]{" b"#)

    conversation.append(try #require(turn))
    conversation.append(UserTurn(content: [.instruction("Next")]))
    for try await _ in provider.stream(request(conversation)) {}
    let input = try #require(try JSONValue(parsing: bodies.value[1])["input"]?.arrayValue)
    let own = input.filter { $0["call_id"] == "c1" }
    #expect(own.map { $0["type"] } == ["function_call", "function_call_output"])
    let written = try JSONValue(parsing: Data(try #require(own[0]["arguments"]?.stringValue).utf8))
    #expect(written == (try JSONValue(parsing: Data(steps.utf8))))
    #expect(own[1]["output"]?.stringValue?.hasPrefix("Step 1: ") == true)
    #expect(own[1]["output"]?.stringValue?.contains("Step 3: ") == true)
  }

  @Test(arguments: [false, true]) func saysWhenThePlanIsUsedUp(duringTheReply: Bool) async throws {
    let error = #""error":{"code":"subscription_sharing_usage_limit_exceeded","message":"limit"}"#
    let body = "{\(error)}"
    let steps: [LoopbackServer.Step] =
      duringTheReply
      ? reply([
        #"{"type":"response.created","response":{}}"#,
        #"{"type":"response.failed","response":{\#(error)}}"#,
      ])
      : [
        .send(
          Array(
            "HTTP/1.1 429 Too Many Requests\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
              .utf8)), .close,
      ]
    let asked = Locked(0)
    let server = try LoopbackServer { _ in
      asked.update { $0 += 1 }
      return steps
    }
    let provider = try provider(server)
    var conversation = Conversation()
    conversation.append(UserTurn(content: [.instruction("Hi")]))
    do {
      for try await _ in provider.stream(request(conversation)) {}
      Issue.record("It has to fail.")
    } catch ProviderError.billing(let message) {
      #expect(message.contains("usage limit") && message.contains("ChatGPT"))
    }
    #expect(asked.value == 1)
  }
}
