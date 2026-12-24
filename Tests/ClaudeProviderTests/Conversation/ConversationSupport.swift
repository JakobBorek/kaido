import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

// MARK: - Recorded streams

/// Turns recorded server-sent events into what the wire hands over.
enum Recording {
  static func events(_ text: String) -> [WireEvent] {
    text.components(separatedBy: "\n\n").compactMap { chunk in
      var type = ""
      var data = ""
      for line in chunk.split(separator: "\n") {
        if line.hasPrefix("event: ") { type = String(line.dropFirst(7)) }
        if line.hasPrefix("data: ") { data += line.dropFirst(6) }
      }
      guard let value = try? JSONValue(parsing: data) else { return nil }
      return WireEvent(type: type, data: value, receivedAt: MonotonicTime(nanoseconds: 1_000))
    }
  }

  /// The events with the byte at which each is complete, to cut a stream anywhere.
  static func timeline(_ text: String) -> [(end: Int, event: WireEvent)] {
    var end = 0
    return text.components(separatedBy: "\n\n").flatMap { chunk in
      end += chunk.utf8.count + 2
      return events(chunk).map { (end, $0) }
    }
  }

  /// The complete events in the first `count` bytes, as a connection that broke there delivers them.
  static func events(_ text: String, cutAt count: Int) -> [WireEvent] {
    timeline(text).filter { $0.end <= count }.map(\.event)
  }

  static func start(model: String = "claude-opus-5-6", usage: String = defaultUsage) -> String {
    """
    event: message_start
    data: {"type":"message_start","message":{"id":"msg_01","type":"message","role":"assistant",\
    "model":"\(model)","content":[],"stop_reason":null,"stop_sequence":null,"usage":\(usage)}}


    """
  }

  static let defaultUsage =
    #"{"input_tokens":120,"cache_creation_input_tokens":3000,"cache_read_input_tokens":9000,"#
    + #""cache_creation":{"ephemeral_5m_input_tokens":3000,"ephemeral_1h_input_tokens":0},"#
    + #""output_tokens":1}"#

  static func end(_ reason: String, output: Int = 90, details: String = "null") -> String {
    """
    event: message_delta
    data: {"type":"message_delta","delta":{"stop_reason":"\(reason)","stop_sequence":null,\
    "stop_details":\(details)},"usage":{"output_tokens":\(output)}}

    event: message_stop
    data: {"type":"message_stop"}


    """
  }

  static func block(_ index: Int, _ start: String, _ deltas: [String] = [], closes: Bool = true)
    -> String
  {
    var text = """
      event: content_block_start
      data: {"type":"content_block_start","index":\(index),"content_block":\(start)}


      """
    for delta in deltas {
      text += """
        event: content_block_delta
        data: {"type":"content_block_delta","index":\(index),"delta":\(delta)}


        """
    }
    if closes {
      text += """
        event: content_block_stop
        data: {"type":"content_block_stop","index":\(index)}


        """
    }
    return text
  }

  static func thinking(_ index: Int, signature: String) -> String {
    block(
      index, #"{"type":"thinking","thinking":"","signature":""}"#,
      [
        #"{"type":"thinking_delta","thinking":""}"#,
        #"{"type":"signature_delta","signature":\#(quoted(signature))}"#,
      ])
  }

  static func text(_ index: Int, _ parts: String...) -> String {
    block(
      index, #"{"type":"text","text":""}"#,
      parts.map { #"{"type":"text_delta","text":\#(quoted($0))}"# })
  }

  /// A member of the computer toolset. Its input arrives in one piece.
  static func member(_ index: Int, id: String, _ name: String, _ input: String) -> String {
    block(
      index,
      #"{"type":"tool_use","id":"\#(id)","name":"\#(name)","toolset_name":"computer","input":{}}"#,
      [#"{"type":"input_json_delta","partial_json":\#(quoted(input))}"#])
  }

  /// One of Wingsuit's tools. Its input arrives in pieces.
  static func tool(
    _ index: Int, id: String, _ name: String, _ parts: [String], closes: Bool = true
  ) -> String {
    block(
      index, #"{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":{}}"#,
      parts.map { #"{"type":"input_json_delta","partial_json":\#(quoted($0))}"# }, closes: closes)
  }

  static func quoted(_ text: String) -> String { JSONValue.string(text).jsonString }
}

// MARK: - Fakes

/// Plays back scripted replies and keeps the requests.
final class ScriptedTransport: WireTransport {
  struct Reply: Sendable {
    var events: [WireEvent] = []
    var error: ProviderError?
    /// Never ends, like a server that went silent.
    var hangs = false

    static func recording(_ text: String) -> Reply { Reply(events: Recording.events(text)) }
    static func recording(_ text: String, cutAt count: Int, error: ProviderError?) -> Reply {
      Reply(events: Recording.events(text, cutAt: count), error: error)
    }
    static func failure(_ error: ProviderError) -> Reply { Reply(error: error) }
  }

  let requests = Locked<[WireRequest]>([])
  let warmUps = Locked(0)
  let cancellations = Locked(0)
  private let replies: Locked<[Reply]>

  init(_ replies: [Reply]) { self.replies = Locked(replies) }

  func warmUp() async throws { warmUps.update { $0 += 1 } }

  func fetch(path: String, headers: [String: String]) async throws -> JSONValue { .null }

  /// What came through `send`, and how long the answer takes.
  let sent = Locked<[WireRequest]>([])
  let sendTime = Locked(Duration.zero)
  func send(_ request: WireRequest) async throws -> JSONValue {
    sent.update { $0.append(request) }
    try await Task.sleep(for: sendTime.value)
    return [
      "content": [], "stop_reason": "max_tokens",
      "usage": [
        "input_tokens": 2, "output_tokens": 0, "cache_creation_input_tokens": 9000,
        "cache_read_input_tokens": 0, "cache_creation": ["ephemeral_1h_input_tokens": 9000],
      ],
    ]
  }

  func stream(_ request: WireRequest) -> AsyncThrowingStream<WireEvent, any Error> {
    requests.update { $0.append(request) }
    let reply = replies.update {
      $0.isEmpty ? .failure(.network("no reply left")) : $0.removeFirst()
    }
    return AsyncThrowingStream { continuation in
      continuation.onTermination = { [cancellations] reason in
        if case .cancelled = reason { cancellations.update { $0 += 1 } }
      }
      for event in reply.events { continuation.yield(event) }
      if !reply.hangs { continuation.finish(throwing: reply.error) }
    }
  }
}

final class ScriptedCatalog: ModelCatalog {
  let options = Locked<(body: [String: JSONValue], headers: [String: String])>(([:], [:]))
  let models: [ModelInfo]

  init(models: [ModelInfo] = []) { self.models = models }

  func model(for speed: ModelSpeed, override: String?) async -> String {
    override ?? (speed == .fastest ? "claude-sonnet-5-6" : "claude-opus-5-6")
  }
  func speedOptions(
    for speed: ModelSpeed, model: String
  ) async -> (body: [String: JSONValue], headers: [String: String]) { options.value }
  func price(of model: String) -> ModelPrice {
    ModelPrice(input: 4, output: 20, cacheRead: 0.2, cacheWrite5m: 5, cacheWrite1h: 8)
  }
  func availableModels() async throws -> [ModelInfo] { models }
}

extension ReplyRetries {
  /// Notes the waits instead of waiting.
  static func recording(_ waits: Locked<[Duration]>) -> ReplyRetries {
    ReplyRetries(sleep: { wait in waits.update { $0.append(wait) } }, jitter: { 0 })
  }
}

// MARK: - Pictures

extension EncodedImage {
  /// Recognizable bytes instead of a real JPEG.
  static func fake(
    _ name: String = "screen", _ size: PixelSize = PixelSize(width: 1280, height: 800),
    sequence: UInt64 = 1, at milliseconds: UInt64 = 1_000, region: ScreenRect? = nil
  ) -> EncodedImage {
    EncodedImage(
      data: Data(name.utf8), format: .jpeg,
      geometry: FrameGeometry(
        displayID: 1, region: region ?? DisplayInfo.macBook.frame, imageSize: size),
      frameSequence: sequence,
      capturedAt: MonotonicTime(nanoseconds: milliseconds * 1_000_000))
  }

  static func frame(_ name: String, sequence: UInt64, at milliseconds: UInt64) -> EncodedImage {
    fake(name, PixelSize(width: 640, height: 400), sequence: sequence, at: milliseconds)
  }
}

// MARK: - Conversations

extension AssistantTurn {
  /// The turn a recorded stream becomes.
  init(recording text: String) throws {
    var reply = ReplyAssembler(model: "claude-opus-5-6")
    for event in Recording.events(text) { _ = try reply.ingest(event) }
    self = reply.turn()
  }
}

extension ModelRequest {
  static let testTask = TaskID(UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16)))

  /// A request with a short prompt and one tool, so expected bodies stay readable.
  static func test(
    _ conversation: Conversation, tools: [ToolDefinition] = [.sample],
    system: SystemPrompt = SystemPrompt(base: "Be Wingsuit."), hasComputerTools: Bool = true,
    speed: ModelSpeed = .standard, override: String? = nil
  ) -> ModelRequest {
    ModelRequest(
      taskID: testTask, turn: 1, system: system, tools: tools,
      includesComputerTools: hasComputerTools, conversation: conversation, speed: speed,
      modelOverride: override)
  }
}

extension ToolDefinition {
  static let sample = ToolDefinition(
    name: "open_app", description: "Open an app.",
    inputSchema: ["type": "object", "properties": [:]], access: .input)
}

extension Conversation {
  init(_ items: [ConversationItem]) {
    self.init()
    for item in items {
      switch item {
      case .compacted(let history): compact(first: 0, into: history)
      case .user(let turn): append(turn)
      case .assistant(let turn): append(turn)
      }
    }
  }
}

// MARK: - Bodies

enum Body {
  /// Removes the line breaks and indentation of a readable expectation, but nothing inside strings.
  static func compact(_ text: String) -> String {
    var result = ""
    var isInString = false
    var isEscaped = false
    for character in text {
      if isInString {
        result.append(character)
        if isEscaped {
          isEscaped = false
        } else if character == "\\" {
          isEscaped = true
        } else if character == "\"" {
          isInString = false
        }
      } else if !character.isWhitespace {
        result.append(character)
        isInString = character == "\""
      }
    }
    return result
  }

  static let marker = ",\"cache_control\":{\"type\":\"ephemeral\"}"

  static func text(_ request: WireRequest) -> String {
    String(decoding: request.body, as: UTF8.self)
  }

  /// The serialized `messages` without the closing bracket and without cache markers, which move
  /// from turn to turn and aren't part of what the model reads.
  static func messages(_ request: WireRequest) throws -> String {
    String(decoding: try messageBytes(request), as: UTF8.self)
  }

  static func messageBytes(_ request: WireRequest) throws -> Data {
    let start = try #require(request.body.range(of: Data(",\"messages\":[".utf8)))
    return unmarked(request.body[start.upperBound...].dropLast(2))
  }

  static func unmarked(_ bytes: Data) -> Data {
    var result = Data()
    var rest = bytes[...]
    while let range = rest.range(of: Data(marker.utf8)) {
      result += rest[..<range.lowerBound]
      rest = rest[range.upperBound...]
    }
    return result + rest
  }

  /// The bytes up to each cache marker, without the markers.
  static func markedPrefixes(_ request: WireRequest) -> [Data] {
    var ends: [Data] = []
    var rest = request.body[...]
    while let range = rest.range(of: Data(marker.utf8)) {
      ends.append((ends.last ?? Data()) + rest[..<range.lowerBound])
      rest = rest[range.upperBound...]
    }
    return ends
  }

  static func markerCount(_ request: WireRequest) -> Int {
    text(request).components(separatedBy: ",\"cache_control\":{\"type\":\"ephemeral\"").count - 1
  }
}
