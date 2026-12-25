import Foundation
import WingsuitCore

/// Puts a streamed reply together and hands out each call as soon as it's complete.
struct ChatReply {
  private struct Call {
    var id: String
    var name = ""
    var arguments = ""
    /// Fields we don't know, such as a signature the service wants back with the call.
    var extra: [String: JSONValue] = [:]
    var isDelivered = false
  }

  let turn: Int
  private(set) var model: String
  private(set) var text = ""
  private(set) var usage: TokenUsage?
  private(set) var hasStarted = false
  private var reason: String?
  private var refusal = ""
  private var order: [Int] = []
  private var parts: [Int: Call] = [:]
  private(set) var calls: [ToolCall] = []
  private var reasoning: [JSONValue] = []

  init(model: String, turn: Int) {
    self.model = model
    self.turn = turn
  }

  /// With `callsAreWhole` a call goes out at once. Otherwise more of it may follow.
  mutating func ingest(
    _ chunk: JSONValue, callsAreWhole: Bool = false
  ) throws(ProviderError) -> [ModelStreamEvent] {
    if let error = chunk["error"], !error.isNull {
      throw ChatFailure.error(
        status: error["code"]?.intValue ?? 500, message: error["message"]?.stringValue ?? "",
        retryAfter: nil)
    }
    var events: [ModelStreamEvent] = []
    if !hasStarted {
      hasStarted = true
      events.append(.started(model: model))
    }
    if let object = chunk["usage"], object.objectValue != nil { usage = Self.usage(object) }
    guard let choice = chunk["choices"]?[0] else { return events }
    if let delta = choice["delta"] {
      if let words = delta["content"]?.stringValue, !words.isEmpty {
        text += words
        events.append(.text(words))
      }
      if let words = delta["refusal"]?.stringValue { refusal += words }
      if let details = delta["reasoning_details"]?.arrayValue { reasoning += details }
      for fragment in delta["tool_calls"]?.arrayValue ?? [] { events += add(fragment) }
      if callsAreWhole { events += deliver(upTo: nil) }
      if events.isEmpty { events.append(.thinking) }
    }
    if let reason = choice["finish_reason"]?.stringValue {
      self.reason = reason
      events += deliver(upTo: nil)
    }
    return events
  }

  /// The service said that's all, with or without a reason.
  mutating func end() -> [ModelStreamEvent] { deliver(upTo: nil) }

  private mutating func add(_ fragment: JSONValue) -> [ModelStreamEvent] {
    var events: [ModelStreamEvent] = []
    let id = fragment["id"]?.stringValue ?? ""
    var index = fragment["index"]?.intValue ?? order.last ?? 0
    // Some services send whole calls and count none of them.
    if let known = parts[index], !id.isEmpty, known.id != id { index = (order.max() ?? 0) + 1 }
    if parts[index] == nil {
      events += deliver(upTo: index)
      parts[index] = Call(id: id.isEmpty ? "call_\(turn)_\(index)" : id)
      order.append(index)
    }
    let function = fragment["function"]
    if let name = function?["name"]?.stringValue, !name.isEmpty, parts[index]!.name.isEmpty {
      parts[index]!.name = name
      events.append(.toolCallStarted(id: parts[index]!.id, name: name))
    }
    parts[index]!.arguments += function?["arguments"]?.stringValue ?? ""
    for (key, value) in fragment.objectValue ?? [:]
    where !["index", "id", "type", "function"].contains(key) && !value.isNull {
      parts[index]!.extra[key] = value
    }
    return events
  }

  /// Everything before the call that's still arriving, or all of them.
  private mutating func deliver(upTo open: Int?) -> [ModelStreamEvent] {
    var events: [ModelStreamEvent] = []
    for index in order where index != open && !parts[index]!.isDelivered {
      parts[index]!.isDelivered = true
      let part = parts[index]!
      let call = ToolCall(
        id: part.id,
        toolset: ComputerAction.allNames.contains(part.name) ? ToolCodec.toolsetName : nil,
        name: part.name, inputText: part.arguments)
      calls.append(call)
      events.append(.toolCall(call))
    }
    return events
  }

  var stopReason: StopReason {
    if !calls.isEmpty { return .toolUse }
    if !refusal.isEmpty { return .refusal(category: nil, explanation: refusal) }
    return switch reason {
    case "length": .maxTokens
    case "content_filter": .refusal(category: nil, explanation: nil)
    case "stop", "tool_calls", "function_call", nil: .endTurn
    case .some(let other): .other(other)
    }
  }

  func finished() -> AssistantTurn {
    let written = order.compactMap { parts[$0] }.map { part -> JSONValue in
      var object = part.extra
      object["id"] = .string(part.id)
      object["type"] = "function"
      object["function"] = .object([
        "name": .string(part.name),
        // Broken arguments would make the service refuse every later request.
        "arguments": .string(
          (try? JSONValue(parsing: part.arguments)) == nil ? "{}" : part.arguments),
      ])
      return .object(object)
    }
    let raw = ChatMessages.assistant(
      text: text, calls: written,
      extra: reasoning.isEmpty ? [:] : ["reasoning_details": .array(reasoning)])
    return AssistantTurn(
      providerID: ChatMessages.providerID, model: model, rawContent: raw.serialized(), text: text,
      toolCalls: calls, stopReason: stopReason)
  }

  /// When the service doesn't say, a careful guess, so the spending limits hold.
  func usage(sent bytes: Int, pictures: Int) -> TokenUsage {
    usage
      ?? TokenUsage(
        input: bytes / 3 + pictures * 1500,
        output: (text.utf8.count + parts.values.reduce(0) { $0 + $1.arguments.utf8.count }) / 3 + 50
      )
  }

  private static func usage(_ object: JSONValue) -> TokenUsage {
    let all = object["prompt_tokens"]?.intValue ?? 0
    let cached = object["prompt_tokens_details"]?["cached_tokens"]?.intValue ?? 0
    return TokenUsage(
      input: max(0, all - cached), output: object["completion_tokens"]?.intValue ?? 0,
      cacheRead: min(all, cached))
  }
}

enum ChatFailure {
  static func error(status: Int, message: String, retryAfter: Duration?) -> ProviderError {
    let words = message.lowercased()
    func says(_ parts: String...) -> Bool { parts.contains(where: words.contains) }
    switch status {
    case 401, 403: return .invalidCredential
    case 400 where says("api key", "api_key"): return .invalidCredential
    case 402: return .billing(message)
    case 429 where says("quota", "billing", "credit"): return .billing(message)
    case 429: return .rateLimited(retryAfter: retryAfter)
    case 413: return .contextTooLong
    case 400 where says("context length", "context_length", "too many tokens", "maximum context"):
      return .contextTooLong
    case 400, 404, 422:
      if says("image", "vision", "modalit"), says("support", "invalid content") {
        return .modelUnavailable("can't see the screen, so it")
      }
      return status == 404 ? .modelUnavailable("you chose") : .badRequest(message)
    case 503, 529: return .overloaded
    default: return .server(status: status, message: message)
    }
  }
}
