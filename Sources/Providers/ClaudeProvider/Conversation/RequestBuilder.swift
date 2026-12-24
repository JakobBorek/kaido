import Foundation
import Synchronization
import WingsuitCore

/// Values of the `anthropic-beta` header that requests may need.
enum Beta {
  static let compaction = "compact-2026-09-04"
  static let bindingControls = "thinking-binding-controls-2026-08-01"
  static let displayUpdates = "thinking-display-updates-2026-08-18"
  static let header = "anthropic-beta"
}

/// Everything about a request that isn't in `ModelRequest`.
struct RequestOptions: Sendable {
  var model: String
  /// Extra fields and headers for the model speed, from the catalog.
  var body: [String: JSONValue] = [:]
  var headers: [String: String] = [:]
  /// Has the API drop thinking that no longer matches the conversation instead of rejecting the
  /// request. Once a conversation needs it, all its later requests do.
  var dropsInvalidThinking = false
  /// Shows the notes the model writes between calls. Off until the bench shows it helps.
  var showsUpdates = false
  /// Asks for a summary in place of a reply, following these instructions.
  var summaryInstructions: String?
  /// Overrides the request's own limit.
  var maxTokens: Int?
  /// Acts without a thinking phase first. Only some models take that.
  var skipsThinking = false
}

/// Writes request bodies for the Messages API.
///
/// Equal input gives equal bytes. The volatile part comes last: tools, system prompt, then the
/// messages, as the prompt cache wants it.
final class RequestBuilder: Sendable {
  static let path = "/v1/messages"
  /// The API takes four cache markers per request.
  static let maximumMarkers = 4
  static let toolsetType = "computer_toolset_20260801"

  /// For what's the same in every task. It outlives the breaks between them, so coming back after ten
  /// minutes doesn't start with six seconds of reading.
  private static let lasting: StaticString =
    ",\"cache_control\":{\"type\":\"ephemeral\",\"ttl\":\"1h\"}"
  private static let markerData = Data(",\"cache_control\":{\"type\":\"ephemeral\"}".utf8)

  private struct Preamble: Sendable {
    var tools: [ToolDefinition]
    var hasComputerTools: Bool
    var system: [String]
    var bytes: Data
  }

  private let segments = SegmentCache()
  private let preamble = Mutex<Preamble?>(nil)

  /// How the screen is attached. See `MessageEncoder.answersOwnScreenshot`.
  let answersOwnScreenshot: Bool

  init(answersOwnScreenshot: Bool = true) {
    self.answersOwnScreenshot = answersOwnScreenshot
  }

  func build(
    _ request: ModelRequest, options: RequestOptions
  ) throws(ProviderError) -> WireRequest {
    let encoder = MessageEncoder(
      hasComputerTools: request.includesComputerTools,
      hasTools: request.includesComputerTools || !request.tools.isEmpty,
      answersOwnScreenshot: answersOwnScreenshot)
    let entries = segments.entries(
      for: request.conversation.items, key: .init(task: request.taskID, encoder: encoder))
    let closing = encoder.closing(after: entries.last?.after ?? Joint())
    guard entries.contains(where: { !$0.segment.bytes.isEmpty }) else {
      throw .badRequest("The conversation is empty.")
    }

    let head = preamble(for: request)
    let size = entries.reduce(closing.bytes.count + head.count + 1024) {
      $0 + $1.segment.bytes.count + 1
    }
    var json = JSONWriter(capacity: size)
    writeParameters(of: request, options: options, into: &json)
    json.raw(head)
    json.raw(",\"messages\":[")
    // The newest user turns get the markers that tools and system prompt leave over. The one before
    // last is where the previous request ended, so what it cached is found again exactly there.
    let available = Self.maximumMarkers - 1 - (encoder.hasTools ? 1 : 0)
    let marked = Set(
      entries.indices.filter { entries[$0].segment.markerOffset != nil }.suffix(available))
    var isFirst = true
    for (index, entry) in entries.enumerated() where !entry.segment.bytes.isEmpty {
      if !isFirst { json.raw(",") }
      isFirst = false
      let bytes = entry.segment.bytes
      if marked.contains(index), let offset = entry.segment.markerOffset {
        json.raw(bytes.prefix(offset))
        json.raw(Self.markerData)
        json.raw(bytes.dropFirst(offset))
      } else {
        json.raw(bytes)
      }
    }
    if !closing.bytes.isEmpty {
      json.raw(",")
      json.raw(closing.bytes)
    }
    json.raw("]}")

    var betas: Set<String> = []
    if options.dropsInvalidThinking { betas.insert(Beta.bindingControls) }
    if options.showsUpdates { betas.insert(Beta.displayUpdates) }
    if options.summaryInstructions != nil || HistoryRecord.holdsSummary(request.conversation) {
      betas.insert(Beta.compaction)
    }
    return WireRequest(
      path: Self.path, headers: Self.headers(options.headers, adding: betas), body: json.data)
  }

  private func writeParameters(
    of request: ModelRequest, options: RequestOptions, into json: inout JSONWriter
  ) {
    json.raw("{\"model\":")
    json.string(options.model)
    json.raw(",\"max_tokens\":")
    json.int(options.maxTokens ?? request.maxOutputTokens)
    // A request without output can't stream.
    json.raw(options.maxTokens == 0 ? "" : ",\"stream\":true")
    json.raw(",\"thinking\":{\"type\":")
    json.string(options.skipsThinking ? "disabled" : "adaptive")
    if options.showsUpdates, !options.skipsThinking { json.raw(",\"display\":\"updates\"") }
    if options.dropsInvalidThinking, !options.skipsThinking {
      json.raw(",\"block_binding\":{\"prefix_mismatch_behavior\":\"drop_block\"}")
    }
    json.raw("},\"output_config\":{\"effort\":")
    json.string(request.effort.rawValue)
    json.raw("}")
    // Allowed only next to tools. `auto` is the only choice these models take.
    if request.includesComputerTools || !request.tools.isEmpty {
      json.raw(",\"tool_choice\":{\"type\":\"auto\"}")
    }
    for key in options.body.keys.sorted() {
      guard !Self.ownFields.contains(key), let value = options.body[key] else {
        Log.provider.fault("the model catalog tried to set \(key, privacy: .public)")
        continue
      }
      json.raw(",")
      json.string(key)
      json.raw(":")
      json.value(value)
    }
    if let instructions = options.summaryInstructions {
      json.raw(",\"compaction\":{\"type\":\"summarize\"")
      if !instructions.isEmpty {
        json.raw(",\"instructions\":")
        json.string(instructions)
      }
      json.raw("}")
    }
  }

  private static let ownFields: Set<String> = [
    "model", "max_tokens", "stream", "thinking", "output_config", "tool_choice", "tools", "system",
    "messages", "compaction",
  ]

  /// `,"tools":[…],"system":[…]`. It rarely changes, so the last one is kept.
  private func preamble(for request: ModelRequest) -> Data {
    let system = Prompts.system(for: request)
    let known = preamble.withLock { $0 }
    if let known, known.hasComputerTools == request.includesComputerTools, known.system == system,
      known.tools == request.tools
    {
      return known.bytes
    }
    var json = JSONWriter(capacity: 32_768)
    if request.includesComputerTools || !request.tools.isEmpty {
      json.raw(",\"tools\":[")
      for (index, tool) in request.tools.enumerated() {
        if index > 0 { json.raw(",") }
        let isLast = index == request.tools.count - 1 && !request.includesComputerTools
        write(tool, isMarked: isLast, into: &json)
      }
      if request.includesComputerTools {
        // Last, so its marker covers every tool. It takes no name, display size or beta header.
        if !request.tools.isEmpty { json.raw(",") }
        json.raw("{\"type\":")
        json.string(Self.toolsetType)
        json.raw(Self.lasting)
        json.raw("}")
      }
      json.raw("]")
    }
    json.raw(",\"system\":[")
    for (index, text) in system.enumerated() {
      if index > 0 { json.raw(",") }
      json.raw("{\"type\":\"text\",\"text\":")
      json.string(text)
      if index == system.count - 1 { json.raw(Self.lasting) }
      json.raw("}")
    }
    json.raw("]")
    let fresh = Preamble(
      tools: request.tools, hasComputerTools: request.includesComputerTools, system: system,
      bytes: json.data)
    preamble.withLock { $0 = fresh }
    return fresh.bytes
  }

  private func write(_ tool: ToolDefinition, isMarked: Bool, into json: inout JSONWriter) {
    json.raw("{\"name\":")
    json.string(tool.name)
    json.raw(",\"description\":")
    json.string(tool.description)
    json.raw(",\"input_schema\":")
    json.value(tool.inputSchema)
    if tool.isStrict { json.raw(",\"strict\":true") }
    if tool.streamsInputEagerly { json.raw(",\"eager_input_streaming\":true") }
    if isMarked { json.raw(Self.lasting) }
    json.raw("}")
  }

  /// Joins our beta values with any the catalog asks for: the header may appear only once.
  static func headers(
    _ headers: [String: String], adding betas: Set<String>
  ) -> [String: String] {
    var result: [String: String] = [:]
    var betas = betas
    for (name, value) in headers {
      if name.lowercased() == Beta.header {
        for part in value.split(separator: ",") {
          betas.insert(part.trimmingCharacters(in: .whitespaces))
        }
      } else {
        result[name] = value
      }
    }
    if !betas.isEmpty { result[Beta.header] = betas.sorted().joined(separator: ",") }
    return result
  }
}

/// Keeps the serialized turns of recent conversations, so a request costs only what's new. Encoding
/// forty screenshots again every turn would take longer than everything else together.
final class SegmentCache: Sendable {
  struct Key: Sendable, Hashable {
    var task: TaskID
    var encoder: MessageEncoder
  }

  struct Entry: Sendable {
    var item: ConversationItem
    var before: Joint
    var segment: Segment
    var after: Joint
  }

  private struct Storage {
    var entries: [Key: [Entry]] = [:]
    /// Least recently used first.
    var order: [Key] = []
  }

  /// Conversations kept. A few tasks can run side by side.
  static let capacity = 6
  private let storage = Mutex(Storage())

  func entries(for items: [ConversationItem], key: Key) -> [Entry] {
    let known = storage.withLock { $0.entries[key] ?? [] }
    var result: [Entry] = []
    result.reserveCapacity(items.count)
    var joint = Joint()
    var isKnown = true
    for (index, item) in items.enumerated() {
      if isKnown, index < known.count, known[index].before == joint, known[index].item == item {
        result.append(known[index])
      } else {
        isKnown = false
        let (segment, after) = key.encoder.encode(item, after: joint)
        result.append(Entry(item: item, before: joint, segment: segment, after: after))
      }
      joint = result[index].after
    }
    // A compaction request holds only the start of the conversation. It must not push out the rest.
    guard !isKnown || result.count > known.count else { return result }
    storage.withLock { storage in
      storage.entries[key] = result
      storage.order.removeAll { $0 == key }
      storage.order.append(key)
      while storage.order.count > Self.capacity {
        storage.entries[storage.order.removeFirst()] = nil
      }
    }
    return result
  }
}
