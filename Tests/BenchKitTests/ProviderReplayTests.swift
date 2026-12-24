import ClaudeProvider
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import BenchKit

struct ProviderReplayTests {
  @Test func measuresOnlyLocalWork() async throws {
    let result = try await ProviderReplaySuite().run(iterations: 2, warmups: 1)
    #expect(result.metric == .requestBuild)
    #expect(result.samples.count == 2)
    #expect(result.details.count == 3)
    #expect(result.details.allSatisfy { $0.samples.count == 2 })
    #expect(result.samples.allSatisfy { $0 > 0 && $0.isFinite })
    let report = BenchReport(results: [result], revision: "replay")
    #expect(report.table.contains("Loopback final tool chunk"))
    #expect(report.table.contains("Decoded call to mock click"))
    #expect(!report.table.contains("API request to first action"))
    let json = try JSONValue(parsing: JSONEncoder().encode(report))
    #expect(json["results"]?[0]?["details"]?[1]?["samples"]?.arrayValue?.count == 2)
  }

  @Test func needsMatchingSuccessfulResultAndImage() throws {
    let body =
      #"{"stream":true,"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"a","name":"left_click"}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"a","is_error":false,"content":[{"type":"image","source":{"data":"AA=="}}]}]}]}"#
    try ProviderReplaySuite.validateFollowup(Data(body.utf8), callID: "a")
    #expect(throws: ProviderReplaySuite.Failure.self) {
      try ProviderReplaySuite.validateFollowup(Data(body.utf8), callID: "other")
    }
    for (before, after) in [
      (#""tool_use_id":"a""#, #""tool_use_id":"b""#), ("false", "true"), ("image", "text"),
      ("AA==", ""), ("left_click", "say"), ("assistant", "user"),
    ] {
      let invalid = body.replacingOccurrences(of: before, with: after)
      #expect(throws: ProviderReplaySuite.Failure.self) {
        try ProviderReplaySuite.validateFollowup(Data(invalid.utf8), callID: "a")
      }
    }
  }

  @Test func incompleteStreamFailsWithoutRetry() async throws {
    let server = try LoopbackServer { _ in
      [.eventStreamHead, .chunk(RecordedStreams.beginning), .endOfBody]
    }
    defer { server.stop() }
    let sends = Locked(0)
    let provider = try ClaudeModelProvider(replayPort: server.port) { _ in sends.update { $0 += 1 }
    }
    var conversation = Conversation()
    conversation.append(UserTurn(content: [.instruction("Go")]))
    let request = ModelRequest(
      taskID: TaskID(), turn: 1, system: SystemPrompt(base: ""),
      conversation: conversation)
    do {
      for try await _ in provider.stream(request) {}
      Issue.record("A missing message_stop must fail replay")
    } catch let error as ProviderError {
      guard case .streamInterrupted = error else {
        Issue.record("Unexpected failure: \(error)")
        return
      }
    }
    #expect(sends.value == 1)
    #expect(server.requests.count == 1)
    #expect(server.requests.first?.headers["authorization"] == "Bearer sk-ant-test-replay")
    #expect(throws: ProviderError.self) {
      _ = try ClaudeModelProvider(replayPort: 0) { _ in }
    }
  }
}
