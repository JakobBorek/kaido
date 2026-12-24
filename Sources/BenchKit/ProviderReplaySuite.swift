import Agent
import ClaudeProvider
import CoreGraphics
import Foundation
import Perception
import Safety
import WingsuitCore
import WingsuitMocks

/// Two real Messages POSTs driven by the task loop, using only synthetic observations and input.
public struct ProviderReplaySuite: BenchSuite {
  public let name = "Offline provider replay (loopback HTTP, mock input)"
  public init() {}

  enum Failure: Error {
    case invalidRecording, unexpectedRequest, wrongResult, unexpectedAction, incompleteRun
    case timeout, invalidTimestamps, bufferedReply
  }

  private struct PreparedScreen: ScreenshotPrefetching {
    let image: EncodedImage
    func setActive(_ active: Bool) {}
    func latestScreenshot() -> EncodedImage { image }
  }

  private struct Sample {
    let request: Double
    let delivery: Double
    let dispatch: Double
    let actedWhileStreaming: Bool
  }

  private struct Trace: Sendable {
    var reports: [TurnReport] = []
    var action: ActionRecord?
  }

  public func measure() async throws -> [BenchResult] {
    [try await run(iterations: 60, warmups: 5)]
  }

  func run(iterations: Int, warmups: Int) async throws -> BenchResult {
    let display = DisplayInfo.macBook
    let frame = SyntheticFrame.make(display: display, pixelSize: display.pixelSize) { context in
      context.setFillColor(CGColor(gray: 0.3, alpha: 1))
      for index in 0..<120 {
        context.fill(
          CGRect(x: 28 + index % 4 * 365, y: 30 + index / 4 * 30, width: 140, height: 15))
      }
    }
    let image = try FrameEncoder().encode(frame, options: .screenshot)
    let script = try ReplayScript()
    var samples: [Sample] = []
    for index in -warmups..<iterations {
      try Task.checkCancellation()
      let sample = try await play(script, frame: frame, image: image)
      if index >= 0 { samples.append(sample) }
    }
    // Keep slow samples. If the entire batch waited for message_stop, the path under
    // test was buffered and none of these measurements would establish streaming.
    guard samples.contains(where: \.actedWhileStreaming) else { throw Failure.bufferedReply }
    return BenchResult(
      metric: .requestBuild, samples: samples.map(\.request),
      label: "Replay tool result to next HTTP send (prefetched image)",
      details: [
        .init(label: "Loopback final tool chunk to decoded call", samples: samples.map(\.delivery)),
        .init(label: "Decoded call to mock click", samples: samples.map(\.dispatch)),
        .init(
          label:
            "Final tool chunk to mock click (\(samples.filter(\.actedWhileStreaming).count)/\(samples.count) before stream end)",
          samples: samples.map { $0.delivery + $0.dispatch }),
      ])
  }

  private func play(_ script: ReplayScript, frame: Frame, image: EncodedImage) async throws
    -> Sample
  {
    let chunkAt = Locked<MonotonicTime?>(nil)
    let tailAt = Locked<MonotonicTime?>(nil)
    let sends = Locked<[MonotonicTime]>([])
    let server = try LoopbackServer { request in
      guard request.method == "POST", request.path == "/v1/messages" else {
        return .apiError(400, "invalid_request_error")
      }
      switch request.number {
      case 1: return script.first(mark: { chunkAt.value = .now() }, end: { tailAt.value = .now() })
      case 2: return .eventStream(ReplayScript.answer, piecesOf: 47)
      default: return .apiError(400, "invalid_request_error")
      }
    }
    defer { server.stop() }
    let provider = try ClaudeModelProvider(replayPort: server.port) { time in
      sends.update { $0.append(time) }
    }
    let point = image.geometry.screenPoint(for: ImagePoint(x: 640, y: 401))
    let fixture = MockAccessibility(
      AXSnapshot(
        app: AppInfo(bundleID: AppIdentity.fixtureBundleID, name: "Practice", pid: 0),
        elements: [
          AXElement(
            id: "e1", role: "Button", label: "Next",
            frame: ScreenRect(x: point.x - 50, y: point.y - 16, width: 100, height: 32),
            isPressable: true)
        ]))
    // The local action and reply tail overlap as they would during a gesture. Its
    // duration is outside both dispatch (first event) and request build (result ready).
    let input = MockActuator(duration: .milliseconds(35))
    var settings = WingsuitSettings()
    settings.actionSpeed = .fast
    var deps = AgentDependencies.mock(provider: provider, settings: settings)
    deps.frames = MockFrameSource { _ in frame }
    deps.screenshots = PreparedScreen(image: image)
    deps.accessibility = fixture
    deps.accessibilityActions = fixture
    deps.actuator = input
    deps.safety = SafetyRules()
    let events = deps.events.subscribe()
    let engine = AgentEngine(dependencies: deps)
    let trace: Trace
    do {
      await engine.submit(TaskRequest(text: "Click Next in the practice window", origin: .bench))
      trace = try await Self.collect(events)
    } catch {
      await engine.stop(nil, cause: .quit)
      throw error
    }
    await engine.stop(nil, cause: .quit)
    guard input.performed.value == [.click(.left, count: 1, at: point, modifiers: [])] else {
      throw Failure.unexpectedAction
    }
    let requests = server.requests
    let sent = sends.value
    guard requests.count == 2, sent.count == 2 else { throw Failure.unexpectedRequest }
    let reports = trace.reports
    guard let action = trace.action, action.outcome == .succeeded, let ready = action.finishedAt
    else {
      throw Failure.unexpectedAction
    }
    try Self.validateFollowup(requests[1].body, callID: action.id)
    guard reports.count == 2, reports[0].toolCalls == 1, reports[1].usage.cacheRead == 4520,
      let chunk = chunkAt.value, let tail = tailAt.value, let decoded = reports[0].firstToolCallAt,
      let posted = reports[0].firstActionPostedAt
    else { throw Failure.incompleteRun }
    // Include work between action completion and turn commit, plus the async encoding
    // that happens after the engine hands the request to the provider.
    guard sent[0] <= chunk, chunk <= decoded, decoded <= posted, posted <= ready,
      ready <= reports[0].finishedAt, reports[0].finishedAt <= sent[1]
    else { throw Failure.invalidTimestamps }
    return Sample(
      request: sent[1].milliseconds(since: ready), delivery: decoded.milliseconds(since: chunk),
      dispatch: posted.milliseconds(since: decoded), actedWhileStreaming: posted < tail)
  }

  private static func collect(_ events: AsyncStream<AgentEvent>) async throws -> Trace {
    try await withThrowingTaskGroup(of: Trace.self) { group in
      group.addTask {
        var trace = Trace()
        for await event in events {
          switch event {
          case .turnFinished(_, let report): trace.reports.append(report)
          case .actionFinished(_, let action):
            guard trace.action == nil else { throw Failure.unexpectedAction }
            trace.action = action
          case .reviewOpened, .paused: throw Failure.unexpectedAction
          case .taskChanged(let task) where task.state.isTerminal:
            guard case .finished = task.state else { throw Failure.incompleteRun }
            return trace
          default: break
          }
        }
        throw Failure.incompleteRun
      }
      group.addTask {
        try await Task.sleep(for: .seconds(8))
        throw Failure.timeout
      }
      defer { group.cancelAll() }
      guard let result = try await group.next() else { throw Failure.incompleteRun }
      return result
    }
  }

  /// Check what actually crossed HTTP. A truncated or mismatched turn cannot yield a timing.
  static func validateFollowup(_ body: Data, callID: String) throws {
    let json = try JSONValue(parsing: body)
    guard json["stream"] == true, let messages = json["messages"]?.arrayValue,
      messages.count >= 2, let user = messages.last, user["role"] == "user",
      let assistant = messages.dropLast().last, assistant["role"] == "assistant",
      let call = assistant["content"]?.arrayValue?.first(where: { $0["name"] == "left_click" }),
      call["type"] == "tool_use", call["id"]?.stringValue == callID, !callID.isEmpty,
      let result = user["content"]?.arrayValue?.first(where: {
        $0["tool_use_id"]?.stringValue == callID
      }),
      result["type"] == "tool_result", result["is_error"] == nil || result["is_error"] == false,
      let image = result["content"]?.arrayValue?.first(where: { $0["type"] == "image" }),
      let encoded = image["source"]?["data"]?.stringValue, !encoded.isEmpty
    else { throw Failure.wrongResult }
  }
}

private struct ReplayScript: Sendable {
  let prefix: [UInt8]
  let middle: [UInt8]
  let tool: [UInt8]
  let tail: [UInt8]

  init() throws {
    // Split a multibyte character and the tool's input across separate HTTP chunks.
    let bytes = Array(RecordedStreams.toolUse.utf8)
    guard let split = bytes.firstIndex(of: 0xF0),
      let lastInput = bytes.lastRange(of: Array("event: content_block_delta".utf8))?.lowerBound,
      let end = bytes.firstRange(of: Array("event: message_delta".utf8))?.lowerBound,
      split < lastInput, lastInput < end
    else { throw ProviderReplaySuite.Failure.invalidRecording }
    prefix = Array(bytes[...split])
    middle = Array(bytes[(split + 1)..<lastInput])
    tool = Array(bytes[lastInput..<end])
    tail = Array(bytes[end...])
  }

  func first(mark: @escaping @Sendable () -> Void, end: @escaping @Sendable () -> Void)
    -> [LoopbackServer.Step]
  {
    [
      .eventStreamHead, .chunk(prefix), .pause(.milliseconds(4)),
      .chunk(middle), .pause(.milliseconds(12)),
      .run(mark), .chunk(tool), .pause(.milliseconds(16)),
      .run(end), .chunk(tail), .endOfBody,
    ]
  }

  // Supplied usage proves the decoder carried the cache field through. It is not a cache hit.
  static let answer = """
    event: message_start
    data: {"type":"message_start","message":{"id":"msg_answer","type":"message","role":"assistant","model":"claude-opus-5-6","content":[],"usage":{"input_tokens":78,"cache_read_input_tokens":4520,"output_tokens":1}}}

    event: content_block_start
    data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Done."}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":0}

    event: message_delta
    data: {"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":3}}

    event: message_stop
    data: {"type":"message_stop"}


    """
}
