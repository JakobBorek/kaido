import Foundation
import WingsuitCore

/// Puts one streamed reply together.
///
/// Each tool call comes out the moment its block closes. The content the API sent is kept as it was,
/// thinking included, because it has to go back unchanged.
struct ReplyAssembler {
  private struct Block {
    /// The block as it was announced. Fields Wingsuit doesn't know are kept.
    var fields: [String: JSONValue]
    var type: String
    var text = ""
    var signature: String?
    var input = ""
    var inputAt: MonotonicTime?
    var isClosed = false
  }

  private(set) var model: String
  private(set) var stopReason: StopReason?
  private(set) var calls: [ToolCall] = []
  /// Whether anything arrived. Until then the transport does the retrying.
  private(set) var hasStarted = false
  /// `message_stop` arrived.
  private(set) var isFinished = false
  private var blocks: [Int: Block] = [:]
  private var text = ""
  private var meter = UsageMeter()

  init(model: String) { self.model = model }

  var usage: TokenUsage { meter.usage }

  /// The reply is all there: the stop reason is the last thing that matters.
  var isComplete: Bool { isFinished || stopReason != nil }

  /// A tool call began but never closed. That happens to strict tools on the 5.6 models. Its input is
  /// cut short, so it can't run and can't be sent back.
  var hasOpenCall: Bool { blocks.values.contains { $0.type == "tool_use" && !$0.isClosed } }

  mutating func ingest(_ event: WireEvent) throws(ProviderError) -> [ModelStreamEvent] {
    guard !isFinished else { return [] }
    let isFirst = !hasStarted
    hasStarted = true
    var output: [ModelStreamEvent] = []
    if event.type == "message_start", let message = event.data["message"] {
      if let name = message["model"]?.stringValue, !name.isEmpty { model = name }
      // Fast mode has its own prices, which the catalog knows under this name.
      if message["usage"]?["speed"]?.stringValue == "fast" { model += PriceTable.fastSuffix }
      meter.add(message["usage"])
    }
    if isFirst { output.append(.started(model: model)) }
    switch event.type {
    case "content_block_start": output += try start(event)
    case "content_block_delta": output += try extend(event)
    case "content_block_stop": output += try close(event)
    case "message_delta":
      meter.add(event.data["usage"])
      if let delta = event.data["delta"], let reason = delta["stop_reason"]?.stringValue {
        stopReason = Self.stopReason(reason, details: delta["stop_details"])
      }
    case "message_stop": isFinished = true
    case "ping":
      // A sign of life, as long as nothing else shows that the model is at work.
      if blocks.values.allSatisfy(\.isClosed) { output.append(.thinking) }
    case "error":
      // The transport turns these into errors. One that slips through still ends the reply.
      throw .streamInterrupted(event.data["error"]?["message"]?.stringValue ?? "Unknown error.")
    default: break
    }
    return output
  }

  // MARK: Blocks

  private static func index(of event: WireEvent) throws(ProviderError) -> Int {
    guard let index = event.data["index"]?.intValue else {
      throw .streamInterrupted("The reply can't be read: \(event.type) has no index.")
    }
    return index
  }

  private mutating func start(_ event: WireEvent) throws(ProviderError) -> [ModelStreamEvent] {
    let index = try Self.index(of: event)
    guard let fields = event.data["content_block"]?.objectValue,
      let type = fields["type"]?.stringValue, blocks[index] == nil
    else {
      throw .streamInterrupted("The reply can't be read: a block began twice or without a type.")
    }
    var block = Block(fields: fields, type: type)
    block.signature = fields["signature"]?.stringValue
    var output: [ModelStreamEvent] = []
    switch type {
    case "text":
      block.text = fields["text"]?.stringValue ?? ""
      output = append(block.text, startsBlock: true)
    case "thinking":
      block.text = fields["thinking"]?.stringValue ?? ""
      output = [.thinking]
    case "redacted_thinking": output = [.thinking]
    case "tool_use":
      output = [
        .toolCallStarted(
          id: fields["id"]?.stringValue ?? "", name: fields["name"]?.stringValue ?? "")
      ]
    default: break
    }
    blocks[index] = block
    return output
  }

  private mutating func extend(_ event: WireEvent) throws(ProviderError) -> [ModelStreamEvent] {
    let index = try Self.index(of: event)
    guard var block = blocks[index], !block.isClosed, let delta = event.data["delta"] else {
      throw .streamInterrupted("The reply can't be read: a part arrived outside its block.")
    }
    var output: [ModelStreamEvent] = []
    switch delta["type"]?.stringValue {
    case "text_delta":
      let part = delta["text"]?.stringValue ?? ""
      output = append(part, startsBlock: block.text.isEmpty)
      block.text += part
    case "thinking_delta":
      block.text += delta["thinking"]?.stringValue ?? ""
      output = [.thinking]
    case "signature_delta":
      block.signature = delta["signature"]?.stringValue ?? block.signature
    case "input_json_delta":
      block.input += delta["partial_json"]?.stringValue ?? ""
      block.inputAt = event.receivedAt
    case "compaction_delta":
      block.text += delta["content"]?.stringValue ?? ""
    default: break
    }
    blocks[index] = block
    return output
  }

  private mutating func close(_ event: WireEvent) throws(ProviderError) -> [ModelStreamEvent] {
    let index = try Self.index(of: event)
    guard let block = blocks[index] else {
      throw .streamInterrupted("The reply can't be read: a block ended that never began.")
    }
    // A repeated end must never deliver a call twice.
    guard !block.isClosed else { return [] }
    blocks[index]?.isClosed = true
    switch block.type {
    case "tool_use":
      let call = Self.call(from: block, closedAt: event.receivedAt)
      calls.append(call)
      return [.toolCall(call)]
    case "thinking":
      // Reasoning stays hidden. Text only shows up here when progress notes were asked for.
      let note = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
      return note.isEmpty ? [] : [.progress(note)]
    default: return []
    }
  }

  /// Separates text blocks, so the parts sent out join to the text of the finished turn.
  private mutating func append(_ part: String, startsBlock: Bool) -> [ModelStreamEvent] {
    guard !part.isEmpty else { return [] }
    let part = startsBlock && !text.isEmpty ? "\n\n" + part : part
    text += part
    return [.text(part)]
  }

  private static func call(from block: Block, closedAt: MonotonicTime) -> ToolCall {
    var input = block.input
    // A block can also arrive whole, with its input already in place.
    if input.isEmpty, let whole = block.fields["input"], whole.objectValue?.isEmpty == false {
      input = whole.jsonString
    }
    return ToolCall(
      id: block.fields["id"]?.stringValue ?? "", toolset: block.fields["toolset_name"]?.stringValue,
      name: block.fields["name"]?.stringValue ?? "", inputText: input,
      receivedAt: block.inputAt ?? closedAt)
  }

  // MARK: The finished turn

  func turn() -> AssistantTurn {
    AssistantTurn(
      providerID: ClaudeModelProvider.providerID, model: model, rawContent: rawContent, text: text,
      toolCalls: calls, stopReason: stopReason ?? .other("none"))
  }

  /// The text of the compaction block, when the reply is a summary.
  var summary: String? {
    let block = blocks.values.first { $0.type == "compaction" && $0.isClosed }
    guard let block else { return nil }
    let text = (block.fields["content"]?.stringValue ?? "") + block.text
    return text.contains { !$0.isWhitespace } ? text : nil
  }

  /// The content array as it goes back to the API.
  var rawContent: Data {
    var json = JSONWriter()
    json.raw("[")
    var isFirst = true
    for index in blocks.keys.sorted() {
      guard let block = blocks[index], Self.canReturn(block) else { continue }
      if !isFirst { json.raw(",") }
      isFirst = false
      Self.write(block, into: &json)
    }
    json.raw("]")
    return json.data
  }

  /// Whether the API takes the block back. Empty text isn't allowed in requests, and what never
  /// closed is incomplete: only text is still worth something then.
  private static func canReturn(_ block: Block) -> Bool {
    if block.type == "text" { return !block.text.isEmpty }
    if block.type == "thinking", !block.isClosed { return block.signature?.isEmpty == false }
    return block.isClosed
  }

  private static func write(_ block: Block, into json: inout JSONWriter) {
    var fields = block.fields
    var input: Data?
    switch block.type {
    case "text": fields["text"] = .string(block.text)
    case "thinking":
      fields["thinking"] = .string(block.text)
      if let signature = block.signature { fields["signature"] = .string(signature) }
    case "tool_use":
      // The model's own JSON goes back letter for letter. Input that isn't JSON can't: the result
      // tells the model what arrived.
      input = block.input.isEmpty ? fields["input"]?.serialized() : validInput(block.input)
      input = input ?? Data("{}".utf8)
    case "compaction" where !block.text.isEmpty:
      fields["content"] = .string((fields["content"]?.stringValue ?? "") + block.text)
    default: break
    }
    json.raw("{")
    for (index, key) in fields.keys.sorted().enumerated() {
      if index > 0 { json.raw(",") }
      json.string(key)
      json.raw(":")
      if key == "input", let input {
        json.raw(input)
      } else if let value = fields[key] {
        json.value(value)
      }
    }
    json.raw("}")
  }

  /// The input as JSON bytes when it's an object, nil otherwise.
  ///
  /// These bytes go straight into later requests, where a single stray comma would make the API
  /// reject the whole body, every time. Foundation reads such JSON without complaint, so what isn't
  /// strictly valid is written again.
  static func validInput(_ text: String) -> Data? {
    let data = Data(text.utf8)
    guard let value = try? JSONValue(parsing: data), value.objectValue != nil else { return nil }
    return StrictJSON.isValid(data) ? data : value.serialized()
  }

  static func stopReason(_ name: String, details: JSONValue?) -> StopReason {
    switch name {
    case "end_turn": .endTurn
    case "tool_use": .toolUse
    case "max_tokens": .maxTokens
    case "stop_sequence": .stopSequence
    case "pause_turn": .pauseTurn
    case "refusal":
      .refusal(
        category: details?["category"]?.stringValue,
        explanation: details?["explanation"]?.stringValue)
    case "compaction": .compaction
    case "schema_enforcement_failed": .schemaEnforcementFailed
    case "model_context_window_exceeded": .contextWindowExceeded
    default: .other(name)
    }
  }
}

/// Reads the token counts of a reply. Every report is cumulative, so later ones replace earlier ones.
struct UsageMeter {
  private var counts: [String: Int] = [:]
  private var iterations: [TokenUsage] = []

  mutating func add(_ report: JSONValue?) {
    guard let report, report.objectValue != nil else { return }
    for key in [
      "input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens",
    ] {
      if let count = report[key]?.intValue { counts[key] = count }
    }
    if let hour = report["cache_creation"]?["ephemeral_1h_input_tokens"]?.intValue {
      counts["1h"] = hour
    }
    // Older than the counts above when a later report comes without it.
    iterations = (report["iterations"]?.arrayValue ?? []).map(Self.usage)
  }

  /// A compaction leaves the top-level counts at zero and reports its cost per iteration.
  var usage: TokenUsage {
    if !iterations.isEmpty { return iterations.reduce(TokenUsage(), +) }
    let hour = counts["1h"] ?? 0
    return TokenUsage(
      input: counts["input_tokens"] ?? 0, output: counts["output_tokens"] ?? 0,
      cacheRead: counts["cache_read_input_tokens"] ?? 0,
      cacheWrite5m: max(0, (counts["cache_creation_input_tokens"] ?? 0) - hour), cacheWrite1h: hour)
  }

  private static func usage(_ report: JSONValue) -> TokenUsage {
    let hour = report["cache_creation"]?["ephemeral_1h_input_tokens"]?.intValue ?? 0
    return TokenUsage(
      input: report["input_tokens"]?.intValue ?? 0, output: report["output_tokens"]?.intValue ?? 0,
      cacheRead: report["cache_read_input_tokens"]?.intValue ?? 0,
      cacheWrite5m: max(0, (report["cache_creation_input_tokens"]?.intValue ?? 0) - hour),
      cacheWrite1h: hour)
  }
}
