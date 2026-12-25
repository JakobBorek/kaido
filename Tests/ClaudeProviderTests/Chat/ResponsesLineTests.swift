import Foundation
import Network
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

/// A WebSocket server on this Mac that answers like the service.
private final class LineServer: Sendable {
  let asked = Locked<[(line: Int, body: JSONValue)]>([])
  let opened = Locked(0)
  private let listener: NWListener
  private let queue = DispatchQueue(label: "line")
  var url: URL { URL(string: "ws://127.0.0.1:\(listener.port!.rawValue)/v1/responses")! }

  init(_ answer: @escaping @Sendable (_ number: Int, _ body: JSONValue) -> [String]?) async throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let socket = NWProtocolWebSocket.Options()
    socket.autoReplyPing = true
    socket.maximumMessageSize = 1 << 25
    parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
    listener = try NWListener(using: parameters)
    let (asked, opened, queue) = (asked, opened, queue)
    listener.newConnectionHandler = { connection in
      opened.update { $0 += 1 }
      let line = opened.value
      connection.start(queue: queue)
      @Sendable func listen() {
        connection.receiveMessage { data, _, _, error in
          guard error == nil, let data, let body = try? JSONValue(parsing: data) else { return }
          asked.update { $0.append((line, body)) }
          guard let events = answer(asked.value.count, body) else { return connection.cancel() }
          for event in events {
            connection.send(
              content: Data(event.utf8),
              contentContext: .init(
                identifier: "e", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]),
              completion: .idempotent)
          }
          listen()
        }
      }
      listen()
    }
    let listener = listener
    await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
      listener.stateUpdateHandler = { state in
        if case .ready = state {
          listener.stateUpdateHandler = nil
          ready.resume()
        }
      }
      listener.start(queue: queue)
    }
  }
  deinit { listener.cancel() }
}

@Suite(.timeLimit(.minutes(1))) struct ResponsesLineTests {
  private static func said(_ words: String, id: String) -> [String] {
    [
      #"{"type":"response.created","response":{}}"#,
      #"{"type":"response.output_text.delta","output_index":0,"delta":"\#(words)"}"#,
      #"{"type":"response.completed","response":{"id":"\#(id)","output":[],"usage":{"input_tokens":10,"output_tokens":2}}}"#,
    ]
  }

  private func provider(_ server: LineServer, fallback: LoopbackServer? = nil) throws
    -> ChatModelProvider
  {
    var record = ChatGPTAccount.Record.new()
    (record.clientID, record.refreshToken, record.accessToken) = ("oaiapp_test", "r", "access-1")
    record.expiresAt = .now + 3600
    let file = FileManager.default.temporaryDirectory.appending(path: "line-\(UUID()).json")
    try JSONEncoder().encode(record).write(to: file)
    return ChatModelProvider(
      endpoint: CustomEndpoint(
        baseURL: try #require(URL(string: "http://127.0.0.1:\(fallback?.port ?? 9)/v1")),
        model: "gpt-6.1-terra", usesPlan: true), key: nil,
      account: ChatGPTAccount(file: file) { _ in throw ProviderError.network("") },
      line: server.url,
      isFast: true)
  }

  private func request(_ conversation: Conversation) -> ModelRequest {
    ModelRequest(
      taskID: TaskID(), turn: 1, system: SystemPrompt(base: "Be quick."), conversation: conversation
    )
  }

  private func ask(
    _ provider: ChatModelProvider, _ conversation: inout Conversation, _ words: String
  )
    async throws -> String
  {
    conversation.append(UserTurn(content: [.instruction(words)]))
    var text = ""
    for try await event in provider.stream(request(conversation)) {
      if case .text(let words) = event { text += words }
      if case .finished(let turn) = event { conversation.append(turn) }
    }
    return text
  }

  /// The instructions go ahead, the conversation follows on the same line, and only what's new is sent.
  @Test func onlyWhatIsNewGoesOut() async throws {
    let server = try await LineServer { number, body in
      body["generate"] == false
        ? [#"{"type":"response.completed","response":{"id":"ahead\#(number)"}}"#]
        : Self.said("Answer \(number).", id: "r\(number)")
    }
    let provider = try provider(server)
    _ = try await provider.readAhead(request(Conversation()))
    var talk = Conversation()
    #expect(try await ask(provider, &talk, "First") == "Answer 2.")
    // Behind it the next line is made ready for another task.
    while server.asked.value.count < 3 { try await Task.sleep(for: .milliseconds(5)) }
    #expect(try await ask(provider, &talk, "Second") == "Answer 4.")

    let asked = server.asked.value
    #expect(asked.map(\.line) == [1, 1, 2, 1])
    #expect(asked[0].body["input"] == .array([]) && asked[2].body["generate"] == false)
    #expect(asked[1].body["previous_response_id"] == "ahead1")
    #expect(asked[3].body["previous_response_id"] == "r2")
    let news = try #require(asked[3].body["input"]?.arrayValue)
    #expect(
      news.count == 1 && String(decoding: news[0].serialized(), as: UTF8.self).contains("Second"))
    #expect(asked[3].body["service_tier"] == "priority" && asked[3].body["stream"] == nil)
    #expect(
      asked[3].body["store"] == false
        && asked[3].body["instructions"]?.stringValue?.isEmpty == false)
  }

  /// Whatever happens to the line, the answer comes all the same, with the whole conversation in the request.
  @Test func withoutALineItAsksWithARequest() async throws {
    let body = Self.said("Here.", id: "x").map { "data: \($0)\n\n" }.joined()
    let bodies = Locked<[Data]>([])
    let http = try LoopbackServer { request in
      bodies.update { $0.append(request.body) }
      return [
        .send(
          Array(
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n\(body)"
              .utf8)),
        .close,
      ]
    }
    let server = try await LineServer { number, _ in number == 1 ? Self.said("One.", id: "r1") : nil
    }
    let provider = try provider(server, fallback: http)
    var talk = Conversation()
    #expect(try await ask(provider, &talk, "First") == "One.")
    #expect(try await ask(provider, &talk, "Second") == "Here.")
    let whole = String(decoding: try #require(bodies.value.first), as: UTF8.self)
    #expect(
      whole.contains("First") && whole.contains("Second") && !whole.contains("previous_response_id")
    )
  }

  @Test func aUsedUpPlanIsSaidAtOnce() async throws {
    let server = try await LineServer { _, _ in
      [
        #"{"type":"error","status":429,"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"limit"}}"#
      ]
    }
    let provider = try provider(server)
    var talk = Conversation()
    do {
      _ = try await ask(provider, &talk, "First")
      Issue.record("It has to fail.")
    } catch ProviderError.billing(let message) { #expect(message.contains("usage limit")) }
  }
}
