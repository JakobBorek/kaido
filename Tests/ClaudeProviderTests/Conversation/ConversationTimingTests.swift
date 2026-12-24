import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

/// Real timings, only on a quiet machine:
/// `WINGSUIT_TIMING_TESTS=1 scripts/quiet.sh …`. Numbers from a debug build mean little.
@Suite(
  .serialized,
  .enabled(
    if: ProcessInfo.processInfo.environment["WINGSUIT_TIMING_TESTS"] == "1",
    "set WINGSUIT_TIMING_TESTS=1 to measure"))
struct ConversationTimingTests {
  /// Bytes that compress as badly as a JPEG, about as many as a screenshot has.
  private static func screenshot(_ number: Int, bytes: Int = 150_000) -> EncodedImage {
    var random = SplitMix(seed: UInt64(number))
    var data = Data(capacity: bytes)
    while data.count < bytes {
      withUnsafeBytes(of: random.next()) { data.append(contentsOf: $0) }
    }
    var image = EncodedImage.fake("x", sequence: UInt64(number), at: UInt64(number) * 2_000)
    image.data = data
    return image
  }

  private static let elements = (0..<110).map { index in
    "e\(index) Button \"Item number \(index)\" \(index * 7),\(index * 5) 120x22"
  }.joined(separator: "\n")

  /// A task after `count` user turns, each with an element list and a screenshot.
  private static func task(turns count: Int) throws -> [ConversationItem] {
    var items: [ConversationItem] = []
    var call: ToolCall?
    for turn in 1...count {
      var user = UserTurn(content: [
        .context("app: Mail\n\(elements)\nturn \(turn)"), .image(screenshot(turn), note: nil),
      ])
      if let call { user.results = [ToolResult(call, .ok)] }
      if turn == 1 { user.content.append(.instruction("Sort my mail")) }
      items.append(.user(user))
      guard turn < count else { break }
      let reply = try AssistantTurn(
        recording: Recording.start()
          + Recording.thinking(0, signature: String(repeating: "Ab3/", count: 300))
          + Recording.member(1, id: "toolu_\(turn)", "left_click", #"{"coordinate":[640,60]}"#)
          + Recording.end("tool_use"))
      items.append(.assistant(reply))
      call = reply.toolCalls.first
    }
    return items
  }

  private static func request(_ items: [ConversationItem]) -> ModelRequest {
    .test(Conversation(items), tools: ToolCatalog.all, system: SystemPrompt(base: ""))
  }

  private static func report(_ name: String, _ samples: [Double]) -> LatencySummary? {
    let summary = LatencySummary(metric: .requestBuild, samples: samples)
    if let summary {
      print(
        "TIMING \(name): p50 \(String(format: "%.3f", summary.p50)) ms, "
          + "p90 \(String(format: "%.3f", summary.p90)) ms, \(summary.count) samples")
    }
    return summary
  }

  @Test func buildingRequests() throws {
    let options = RequestOptions(model: "claude-opus-5-6")
    for turns in [1, 10, 40] {
      let items = try Self.task(turns: turns)
      let before = Self.request(Array(items.dropLast(turns > 1 ? 2 : 0)))
      let now = Self.request(items)
      var warm: [Double] = []
      var cold: [Double] = []
      var size = 0
      for _ in 0..<50 {
        let builder = RequestBuilder()
        if turns > 1 { _ = try builder.build(before, options: options) }
        let start = MonotonicTime.now()
        size = try builder.build(now, options: options).body.count
        warm.append(MonotonicTime.now().milliseconds(since: start))
        let fresh = RequestBuilder()
        let coldStart = MonotonicTime.now()
        _ = try fresh.build(now, options: options)
        cold.append(MonotonicTime.now().milliseconds(since: coldStart))
      }
      let name = "turn \(turns), \(size / 1000) kB"
      let summary = try #require(Self.report("request build, \(name)", warm))
      #expect(summary.p50 < 5)
      _ = Self.report("request build without the turn cache, \(name)", cold)
    }
  }

  /// From `stream` to the moment the transport gets the request.
  @Test func fromCallToTransport() async throws {
    let items = try Self.task(turns: 20)
    var samples: [Double] = []
    let reply = Recording.start() + Recording.text(0, "ok") + Recording.end("end_turn")
    for _ in 0..<30 {
      let sent = Locked<MonotonicTime?>(nil)
      let transport = ClockingTransport(sent: sent, events: Recording.events(reply))
      let provider = ClaudeModelProvider(transport: transport, catalog: ScriptedCatalog())
      for try await _ in provider.stream(Self.request(Array(items.dropLast(2)))) {}
      let request = Self.request(items)
      let start = MonotonicTime.now()
      for try await _ in provider.stream(request) {}
      samples.append(try #require(sent.value).milliseconds(since: start))
    }
    let summary = try #require(Self.report("call to transport, turn 20", samples))
    #expect(summary.p50 < 5)
  }

  /// Our own share of the way from an event to a tool call.
  @Test func assemblingReplies() throws {
    let events = Recording.events(
      Recording.start() + Recording.thinking(0, signature: String(repeating: "Ab3/", count: 300))
        + (1...20).map { index in
          Recording.member(index, id: "toolu_\(index)", "left_click", #"{"coordinate":[640,60]}"#)
        }.joined() + Recording.end("tool_use"))
    var samples: [Double] = []
    for _ in 0..<200 {
      let start = MonotonicTime.now()
      var reply = ReplyAssembler(model: "m")
      for event in events { _ = try reply.ingest(event) }
      _ = reply.turn()
      samples.append(MonotonicTime.now().milliseconds(since: start) / 20)
    }
    let summary = try #require(Self.report("assembling, per tool call", samples))
    #expect(summary.p50 < 1)
  }
}

/// Notes when the request arrives.
private struct ClockingTransport: WireTransport {
  var sent: Locked<MonotonicTime?>
  var events: [WireEvent]

  func warmUp() async throws {}
  func fetch(path: String, headers: [String: String]) async throws -> JSONValue { .null }
  func stream(_ request: WireRequest) -> AsyncThrowingStream<WireEvent, any Error> {
    sent.value = .now()
    return AsyncThrowingStream { continuation in
      for event in events { continuation.yield(event) }
      continuation.finish()
    }
  }
}
