import Foundation
import WingsuitCore

/// Turns a conversation into chat-completions messages. The same items always give the same messages, so the
/// service recognizes the beginning and charges less for it.
///
/// Tool answers are text only there, so the screen follows them as a message of its own, inside the tags that mark
/// it as data.
enum ChatMessages {
  static let providerID = "chat"

  static func all(for request: ModelRequest) -> [JSONValue] {
    var messages: [JSONValue] = [
      message("system", .string(Prompts.system(for: request).joined(separator: "\n\n")))
    ]
    var open: [ToolCall] = []
    let hasTools = request.includesComputerTools || !request.tools.isEmpty
    for item in request.conversation.items {
      switch item {
      case .compacted(let history):
        let summary = history.summary.flatMap(MessageEncoder.usable) ?? "Not available."
        messages.append(
          message("user", .string("Summary of the conversation so far:\n\(summary)")))
      case .assistant(let turn):
        // Every call needs its answer before anything else may follow.
        messages += answers(to: open, from: [])
        open = hasTools ? turn.toolCalls : []
        if let own = assistant(turn, hasTools: hasTools) { messages.append(own) }
      case .user(let turn):
        messages += answers(to: open, from: turn.results)
        let answered = Set(open.map(\.id))
        open = []
        let parts = content(of: turn, answered: answered)
        if !parts.isEmpty { messages.append(message("user", .array(parts))) }
      }
    }
    messages += answers(to: open, from: [])
    return messages
  }

  private static func message(_ role: String, _ content: JSONValue) -> JSONValue {
    .object(["role": .string(role), "content": content])
  }

  private static func answers(to calls: [ToolCall], from results: [ToolResult]) -> [JSONValue] {
    calls.map { call in
      let result = results.first { $0.callID == call.id }?.result ?? .notExecuted
      let text = result.content.compactMap { content -> String? in
        if case .text(let text) = content { MessageEncoder.usable(text) } else { nil }
      }.joined(separator: "\n")
      let words = text.isEmpty ? (result.isError ? "Failed." : "OK") : text
      return .object([
        "role": "tool", "tool_call_id": .string(call.id),
        "content": .string(result.isError ? "Error: \(words)" : words),
      ])
    }
  }

  /// Our own replies go back exactly as they came: some services sign them and refuse them changed.
  private static func assistant(_ turn: AssistantTurn, hasTools: Bool) -> JSONValue? {
    if turn.providerID == providerID, hasTools || turn.toolCalls.isEmpty,
      let own = try? JSONValue(parsing: turn.rawContent), own.objectValue != nil
    {
      return own
    }
    let calls = hasTools ? turn.toolCalls : []
    guard MessageEncoder.usable(turn.text) != nil || !calls.isEmpty else { return nil }
    return assistant(
      text: turn.text,
      calls: calls.map { call in
        .object([
          "id": .string(call.id), "type": "function",
          "function": .object([
            "name": .string(call.name),
            "arguments": .string(call.inputText.isEmpty ? "{}" : call.inputText),
          ]),
        ])
      }, extra: [:])
  }

  static func assistant(
    text: String, calls: [JSONValue], extra: [String: JSONValue]
  ) -> JSONValue {
    var object = extra
    object["role"] = "assistant"
    object["content"] = text.isEmpty && !calls.isEmpty ? .null : .string(text)
    if !calls.isEmpty { object["tool_calls"] = .array(calls) }
    return .object(object)
  }

  private static func content(of turn: UserTurn, answered: Set<String>) -> [JSONValue] {
    var examples: [JSONValue] = []
    var facts: [String] = []
    var words: [JSONValue] = []
    var pictures: [(EncodedImage, String?)] = []
    for result in turn.results {
      if !answered.contains(result.callID), !result.result.text.isEmpty {
        facts.append("An action from the reply that broke off: \(result.result.text)")
      }
      for case .image(let image) in result.result.content { pictures.append((image, nil)) }
    }
    for content in turn.content {
      switch content {
      case .instruction(let words_):
        if let text = MessageEncoder.usable(words_) { words.append(part(text)) }
      case .example(let text):
        if let text = MessageEncoder.usable(text) {
          examples.append(part(ScreenData.wrap(text, tag: ScreenData.exampleTag)))
        }
      case .context(let text):
        if let text = MessageEncoder.usable(text) { facts.append(text) }
      case .image(let image, let note): pictures.append((image, note))
      }
    }
    var parts = examples
    if !facts.isEmpty { parts.append(part(ScreenData.wrap(facts.joined(separator: "\n\n")))) }
    // Coordinates refer to the largest picture; the smaller ones show what happened on the way.
    let widest = pictures.filter { $0.0.caption == nil }.map(\.0.size.width).max()
    let now = pictures.lastIndex { $0.0.caption == nil && $0.0.size.width == widest }
    let order = pictures.indices.filter { $0 != now } + [now].compactMap(\.self)
    var seen: Set<UInt64> = []
    for index in order {
      let (image, note) = pictures[index]
      let isNow = index == now
      guard MessageEncoder.problem(with: image) == nil else { continue }
      // The answer to a screenshot and the picture of the turn are often the same frame.
      if !isNow, let now, pictures[now].0.frameSequence == image.frameSequence { continue }
      guard seen.insert(image.frameSequence).inserted || isNow else { continue }
      let title =
        image.caption
        ?? (isNow ? "Screen now, \(image.size.width)x\(image.size.height)" : "On the way")
      let label = [title, note.map(ScreenData.neutralized)].compactMap(\.self)
      parts.append(part(label.joined(separator: ": ")))
      parts.append(
        .object([
          "type": "image_url",
          "image_url": .object([
            "url": .string(
              "data:\(image.format.mediaType);base64,\(image.data.base64EncodedString())")
          ]),
        ]))
    }
    return parts + words
  }

  private static func part(_ text: String) -> JSONValue {
    .object(["type": "text", "text": .string(text)])
  }
}
