import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

/// Conversation and wire together, over real HTTP connections to a scripted server on this Mac.
struct EndToEndTests {
  private static let reply =
    Recording.start() + Recording.thinking(0, signature: "one")
    + Recording.member(1, id: "toolu_a", "left_click", #"{"coordinate":[640,60]}"#)
    + Recording.tool(2, id: "toolu_b", "say", [#"{"text":"#, #""Grüße 🧭"}"#])
    + Recording.end("tool_use")

  private func provider(_ server: LoopbackServer) throws -> ClaudeModelProvider {
    ClaudeModelProvider(
      transport: HTTPTransport(secrets: FixedKey(), endpoint: try APIEndpoint(server.url)),
      catalog: ScriptedCatalog(), retries: .recording(Locked([])))
  }

  /// Three turns of a task, each request compared with what the server really received.
  @Test func aWholeTask() async throws {
    let server = try LoopbackServer { request in
      // Pieces that cut through events, JSON and characters.
      .eventStream(
        request.number == 3
          ? Recording.start() + Recording.text(0, "Done.") + Recording.end("end_turn")
          : Self.reply.replacingOccurrences(of: "toolu_", with: "toolu_\(request.number)_"),
        piecesOf: 7)
    }
    let provider = try provider(server)
    var conversation = Conversation()
    conversation.append(
      UserTurn(content: [
        .instruction("Klick"), .context("app: Mail"), .image(.fake("1"), note: nil),
      ]))
    var sent: [WireRequest] = []
    for turn in 1...3 {
      let request = ModelRequest.test(conversation)
      let expected = try RequestBuilder().build(
        request, options: RequestOptions(model: "claude-opus-5-6"))
      #expect(APIRules.violations(in: expected) == [])
      var calls: [ToolCall] = []
      var finished: AssistantTurn?
      for try await event in provider.stream(request) {
        if case .toolCall(let call) = event { calls.append(call) }
        if case .finished(let turn) = event { finished = turn }
      }
      let received = try #require(server.requests.last)
      #expect(received.body == expected.body)
      #expect(received.path == "/v1/messages")
      sent.append(expected)
      let reply = try #require(finished)
      #expect(reply.toolCalls == calls)
      if turn < 3 {
        #expect(calls.map(\.name) == ["left_click", "say"])
        #expect(calls.last?.action == .success(.say(text: "Grüße 🧭")))
      } else {
        #expect(reply.text == "Done.")
      }
      conversation.append(reply)
      conversation.append(
        UserTurn(
          results: calls.map { ToolResult($0, .ok) },
          content: [.context("turn \(turn)"), .image(.fake("n\(turn)", sequence: 9), note: nil)]))
    }
    #expect(server.requests.count == 3)
    #expect(try Body.messageBytes(sent[2]).starts(with: Body.messageBytes(sent[1])))
    #expect(try Body.messageBytes(sent[1]).starts(with: Body.messageBytes(sent[0])))
  }

  /// The connection is dropped in the middle: before a call it's asked for again, after one it isn't.
  @Test func droppedConnections() async throws {
    let bytes = Array(Self.reply.utf8)
    let firstCall = try #require(Self.reply.range(of: "\"index\":1}\n\n"))
    let firstCallEnd = Self.reply[..<firstCall.upperBound].utf8.count
    let started = Self.reply.range(of: "\n\n").map { Self.reply[..<$0.upperBound].utf8.count } ?? 0
    for cut in [started + 10, firstCallEnd - 5, firstCallEnd, bytes.count - 60] {
      let server = try LoopbackServer { request in
        request.number > 1
          ? .eventStream(Self.reply)
          : [.eventStreamHead, .chunk(bytes[..<cut]), .pause(.milliseconds(50)), .reset]
      }
      var calls: [String] = []
      var isFinished = false
      var failure: ProviderError?
      do {
        for try await event in try provider(server).stream(
          .test(Conversation([.user(UserTurn(content: [.instruction("Go")]))])))
        {
          if case .toolCall(let call) = event { calls.append(call.id) }
          if case .finished = event { isFinished = true }
        }
      } catch {
        failure = error as? ProviderError
      }
      if cut < firstCallEnd {
        #expect(calls == ["toolu_a", "toolu_b"])
        #expect(isFinished && failure == nil)
        #expect(server.requests.count == 2)
      } else {
        #expect(Set(calls).count == calls.count && calls.first == "toolu_a")
        #expect(!isFinished)
        guard case .streamInterrupted = failure else {
          Issue.record("ended with \(String(describing: failure)) at \(cut)")
          continue
        }
        #expect(server.requests.count == 1)
      }
    }
  }

  /// The first action can run while the model is still writing the rest.
  @Test(.timeLimit(.minutes(1))) func actionsArriveWhileTheReplyStreams() async throws {
    let firstCall = try #require(Self.reply.range(of: "\"index\":1}\n\n"))
    let head = String(Self.reply[..<firstCall.upperBound])
    let server = try LoopbackServer { _ in [.eventStreamHead, .chunk(head), .hang] }
    var call: ToolCall?
    for try await event in try provider(server).stream(
      .test(Conversation([.user(UserTurn(content: [.instruction("Go")]))])))
    {
      if case .toolCall(let first) = event {
        call = first
        break
      }
    }
    #expect(call?.id == "toolu_a")
  }

  @Test func compactingOverHTTP() async throws {
    let server = try LoopbackServer { _ in
      .eventStream(CompactionTests.summary("Short."), piecesOf: 50)
    }
    let (conversation, usage) = try await provider(server).compact(
      .test(CompactionTests.conversation(turns: 6)))
    #expect(HistoryRecord.holdsSummary(conversation))
    #expect(usage.output == 900)
    #expect(server.requests.first?.headers["anthropic-beta"] == "compact-2026-09-04")
  }
}
