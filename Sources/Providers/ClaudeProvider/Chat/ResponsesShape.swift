import Foundation
import WingsuitCore

/// OpenAI's newer interface says the same things in another shape. Everything is written for chat completions, and turned into this
/// on the way out and back again on the way in.
enum ResponsesShape {
  /// Our tools have to come in a group of their own.
  static let group = "mac"

  /// These models call one function and wait, even when told that they may call more. So one of the functions takes a
  /// whole list, and the user doesn't wait for a reply per click. Outside of here it looks like separate calls.
  static let bundle = "do_in_order"

  /// The smallest model said it was finished after opening Mail, with the message unsent, every time it was tried. It has to
  /// look at the result first.
  private static func finishesAhead(_ model: String) -> Bool { !model.contains("luna") }

  private static func habits(finishing: Bool) -> String {
    let start = """
      # Several steps in one response
      The user waits about two seconds for each of your responses, however much is in it. So whenever you can foresee more \
      than one step, call `do_in_order` with all of them instead of the functions one by one. You don't need to see the \
      result of one before the next: if one fails, the rest don't run and you're shown why.
      Example: "Set the volume to 30, choose Dark and save" with the controls in the element list is one `do_in_order` with \
      `ax_set_value`, `ax_set_value` and `ax_press`\(finishing ? ", and `task_done` as the last step" : "").
      Leave out what depends on something that isn't on the screen yet. A question you can answer is a single `say`, nothing \
      around it and nothing behind it.
      """
    let end =
      finishing
      ? """
      `task_done` belongs only behind the step that completes everything the user asked for. When something is left, leave it \
      out: opening Mail doesn't send the message.
      """
      : """
      `task_done` is never part of `do_in_order`. Call it alone, once the new picture shows that everything the user asked for \
      is done: opening Mail doesn't send the message.
      """
    let looking = """

      # Look before you ask
      A control you need that isn't in the element list is behind something you can see: a tab, a button with a fitting name, \
      a menu, or further down. Open that and go on. Never tell the user that it isn't on the screen, never tell them to \
      open something themselves, and ask where it is only after you looked in the likely places.
      """
    return start + "\n" + end + "\n" + looking
  }

  private static func bundleFunction(of names: [JSONValue]) -> JSONValue {
    [
      "type": "function", "name": .string(bundle),
      "description":
        "Does several things in one go, one after the other. Each step is one of the other functions with its fields.",
      "parameters": [
        "type": "object", "required": ["steps"],
        "properties": [
          "steps": [
            "type": "array",
            "items": [
              "type": "object", "required": ["name", "arguments"],
              "properties": [
                "name": ["type": "string", "enum": .array(names)],
                "arguments": ["type": "object", "description": "The fields of that function."],
              ],
            ],
          ]
        ],
      ],
    ]
  }

  static func body(_ chat: JSONValue, isFast: Bool = false) -> JSONValue {
    var object: [String: JSONValue] = [
      "model": chat["model"] ?? .null, "stream": true, "store": false, "parallel_tool_calls": true,
      "include": .array(["reasoning.encrypted_content"]),
    ]
    let finishes = finishesAhead(chat["model"]?.stringValue ?? "")
    var input: [JSONValue] = []
    var instructions: [String] = []
    for message in chat["messages"]?.arrayValue ?? [] {
      switch message["role"]?.stringValue {
      case "system": instructions.append(words(message["content"]))
      case "assistant":
        input += message["reasoning_details"]?.arrayValue ?? []
        let said = words(message["content"])
        if !said.isEmpty {
          input.append([
            "type": "message", "role": "assistant",
            "content": .array([["type": "output_text", "text": .string(said)]]),
          ])
        }
        for call in message["tool_calls"]?.arrayValue ?? [] { add(call, to: &input) }
      case "tool": addAnswer(message, to: &input)
      default:
        input.append([
          "type": "message", "role": "user", "content": .array(parts(message["content"])),
        ])
      }
    }
    object["input"] = .array(input)
    if !instructions.isEmpty {
      if chat["tools"] != nil { instructions.append(habits(finishing: finishes)) }
      object["instructions"] = .string(instructions.joined(separator: "\n\n"))
    }
    if let effort = chat["reasoning_effort"] { object["reasoning"] = ["effort": effort] }
    // Answers sooner and writes three times as fast. It uses the plan up faster.
    if isFast { object["service_tier"] = "priority" }
    var tools = (chat["tools"]?.arrayValue ?? []).compactMap { tool -> JSONValue? in
      guard var function = tool["function"]?.objectValue else { return nil }
      function["type"] = "function"
      return .object(function)
    }
    if !tools.isEmpty {
      let names = tools.compactMap { $0["name"] }.filter { finishes || $0 != "task_done" }
      tools.insert(bundleFunction(of: names), at: 0)
      object["tools"] = .array([
        [
          "type": "namespace", "name": .string(group),
          "description": "Everything that can be done on the user's Mac.", "tools": .array(tools),
        ]
      ])
    }
    return .object(object)
  }

  /// `call_1#2` is the third step of `call_1`.
  private static func bundle(of id: String) -> String? {
    id.lastIndex(of: "#").map { String(id[..<$0]) }
  }

  private static func add(_ call: JSONValue, to input: inout [JSONValue]) {
    let id = call["id"]?.stringValue ?? ""
    let name = call["function"]?["name"] ?? ""
    let text = call["function"]?["arguments"]?.stringValue ?? "{}"
    func write(_ id: String, _ name: JSONValue, _ arguments: String) -> JSONValue {
      [
        "type": "function_call", "namespace": .string(group), "call_id": .string(id), "name": name,
        "arguments": .string(arguments),
      ]
    }
    guard let whole = bundle(of: id) else { return input.append(write(id, name, text)) }
    var steps: [JSONValue] = []
    if let last = input.last, last["type"] == "function_call", last["call_id"]?.stringValue == whole
    {
      steps =
        (last["arguments"]?.stringValue).flatMap { try? JSONValue(parsing: Data($0.utf8)) }?[
          "steps"]?.arrayValue ?? []
      input.removeLast()
    }
    steps.append(["name": name, "arguments": (try? JSONValue(parsing: Data(text.utf8))) ?? [:]])
    let all = JSONValue.object(["steps": .array(steps)]).serialized()
    input.append(write(whole, .string(bundle), String(decoding: all, as: UTF8.self)))
  }

  private static func addAnswer(_ message: JSONValue, to input: inout [JSONValue]) {
    let id = message["tool_call_id"]?.stringValue ?? ""
    var text = words(message["content"])
    if let whole = bundle(of: id) {
      text = "Step \((Int(id.dropFirst(whole.count + 1)) ?? 0) + 1): \(text)"
      if let last = input.last, last["type"] == "function_call_output",
        last["call_id"]?.stringValue == whole
      {
        text = (last["output"]?.stringValue ?? "") + "\n" + text
        input.removeLast()
      }
    }
    input.append([
      "type": "function_call_output", "call_id": .string(bundle(of: id) ?? id),
      "output": .string(text),
    ])
  }

  private static func words(_ content: JSONValue?) -> String {
    content?.stringValue
      ?? (content?.arrayValue ?? []).compactMap { $0["text"]?.stringValue }.joined(separator: "\n")
  }

  private static func parts(_ content: JSONValue?) -> [JSONValue] {
    guard let list = content?.arrayValue else {
      return [["type": "input_text", "text": .string(words(content))]]
    }
    return list.compactMap { part in
      if let url = part["image_url"]?["url"] {
        return ["type": "input_image", "image_url": url, "detail": "original"]
      }
      return part["text"].map { ["type": "input_text", "text": $0] }
    }
  }

}

/// Reads the events of one reply.
struct ResponsesReader {
  /// Lists of steps on their way in, by their place in the reply.
  private var bundles: [Int: Steps] = [:]

  /// Finds every step as soon as it's complete, so the first click doesn't wait for the last one.
  private struct Steps {
    var id: String
    private(set) var count = 0
    private var bytes: [UInt8] = []
    private var depth = 0
    private var isInText = false
    private var isEscaped = false

    init(id: String) { self.id = id }

    /// The steps that `text` completes. The list is the third thing opened: `{"steps":[{`.
    mutating func add(_ text: String) -> [JSONValue] {
      var done: [JSONValue] = []
      for byte in text.utf8 {
        if depth >= 3 || (depth == 2 && byte == UInt8(ascii: "{")) { bytes.append(byte) }
        if isInText {
          if isEscaped {
            isEscaped = false
          } else if byte == UInt8(ascii: "\\") {
            isEscaped = true
          } else if byte == UInt8(ascii: "\"") {
            isInText = false
          }
          continue
        }
        switch byte {
        case UInt8(ascii: "\""): isInText = true
        case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
        case UInt8(ascii: "}"), UInt8(ascii: "]"):
          depth -= 1
          guard depth == 2, !bytes.isEmpty else { continue }
          if let step = try? JSONValue(parsing: Data(bytes)), step["name"]?.stringValue != nil {
            done.append(step)
            count += 1
          }
          bytes.removeAll()
        default: break
        }
      }
      return done
    }
  }

  /// One event as the piece of a chat reply it stands for. Nil when it says nothing we need.
  mutating func chunk(_ event: JSONValue) -> JSONValue? {
    func delta(_ fields: [String: JSONValue], ending reason: JSONValue = .null) -> JSONValue {
      ["choices": .array([["delta": .object(fields), "finish_reason": reason]])]
    }
    let item = event["item"]
    // Steps get numbers of their own, so there's room for them.
    let place = event["output_index"]?.intValue ?? 0
    let index = JSONValue.int(place * 1000)
    switch event["type"]?.stringValue {
    case "response.created", "response.reasoning_summary_text.delta": return delta([:])
    case "response.output_text.delta": return delta(["content": event["delta"] ?? ""])
    case "response.refusal.delta": return delta(["refusal": event["delta"] ?? ""])
    case "response.output_item.added" where item?["name"]?.stringValue == ResponsesShape.bundle:
      bundles[place] = Steps(id: item?["call_id"]?.stringValue ?? "")
      return delta([:])
    case "response.function_call_arguments.delta" where bundles[place] != nil:
      let before = bundles[place]?.count ?? 0
      let steps = bundles[place]?.add(event["delta"]?.stringValue ?? "") ?? []
      return delta(["tool_calls": .array(calls(steps, after: before, at: place))])
    case "response.output_item.done" where bundles[place]?.count == 0:
      // Nothing that can be done. It goes on as it is, and the model hears that.
      return delta([
        "tool_calls": .array([
          [
            "index": index, "id": item?["call_id"] ?? "",
            "function": [
              "name": .string(ResponsesShape.bundle), "arguments": item?["arguments"] ?? "{}",
            ],
          ]
        ])
      ])
    case "response.output_item.added" where item?["type"]?.stringValue == "function_call":
      return delta([
        "tool_calls": .array([
          [
            "index": index, "id": item?["call_id"] ?? "",
            "function": ["name": item?["name"] ?? "", "arguments": ""],
          ]
        ])
      ])
    case "response.function_call_arguments.delta":
      return delta([
        "tool_calls": .array([["index": index, "function": ["arguments": event["delta"] ?? ""]]])
      ])
    case "response.output_item.done" where item?["type"]?.stringValue == "reasoning":
      // Goes back with the next request, so the model remembers why it did what it did. Nothing is kept at OpenAI.
      guard var thought = item?.objectValue, thought["encrypted_content"]?.stringValue != nil else {
        return nil
      }
      thought["status"] = nil
      return delta(["reasoning_details": .array([.object(thought)])])
    case "response.completed", "response.incomplete":
      let response = event["response"]
      let hasCalls = response?["output"]?.arrayValue?.contains {
        $0["type"]?.stringValue == "function_call"
      }
      let isWhole = event["type"]?.stringValue == "response.completed"
      var chunk =
        delta([:], ending: isWhole ? (hasCalls == true ? "tool_calls" : "stop") : "length")
        .objectValue ?? [:]
      if let used = response?["usage"], used.objectValue != nil {
        chunk["usage"] = [
          "prompt_tokens": used["input_tokens"] ?? 0,
          "completion_tokens": used["output_tokens"] ?? 0,
          "prompt_tokens_details": [
            "cached_tokens": used["input_tokens_details"]?["cached_tokens"] ?? 0
          ],
        ]
      }
      return .object(chunk)
    default: return nil
    }
  }

  private func calls(_ steps: [JSONValue], after before: Int, at place: Int) -> [JSONValue] {
    steps.enumerated().map { number, step in
      let fields = step["arguments"] ?? [:]
      let written = fields.stringValue ?? String(decoding: fields.serialized(), as: UTF8.self)
      return [
        "index": .int(place * 1000 + before + number),
        "id": .string("\(bundles[place]?.id ?? "")#\(before + number)"),
        "function": ["name": step["name"] ?? "", "arguments": .string(written)],
      ]
    }
  }
}

extension ResponsesShape {
  /// What went wrong, in words for the user. Before a reply begins it's the body of an answer, afterwards an event.
  static func failure(_ body: JSONValue?, status: Int) -> ProviderError? {
    // Over an open line the event says what would have been the status.
    let status = body?["status"]?.intValue ?? status
    let error = body?["response"]?["error"] ?? body?["error"]
    let code = error?["code"]?.stringValue ?? body?["code"]?.stringValue ?? ""
    switch code {
    case "subscription_sharing_usage_limit_exceeded":
      return .billing(
        "You've reached the usage limit of your ChatGPT plan, or the one you set for \(AppIdentity.name) at chatgpt.com/settings/usage."
      )
    case "subscription_sharing_user_not_eligible":
      return .billing("Your ChatGPT plan can't be used in other apps.")
    case "subscription_sharing_invalid_user", "chatpass_v2_scope_not_authorized",
      "chatpass_v2_invalid_authorization_context":
      return .invalidCredential
    case "subscription_sharing_unsupported_capability":
      return .badRequest(
        (error?["message"]?.stringValue ?? "") + " " + (error?["param"]?.stringValue ?? ""))
    case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
      return .network("ChatGPT is busy.")
    default:
      guard
        body?["type"]?.stringValue == "response.failed" || body?["type"]?.stringValue == "error"
          || body?["detail"] != nil
      else { return nil }
      let message =
        error?["message"]?.stringValue ?? body?["message"]?.stringValue ?? body?["detail"]?
        .stringValue ?? code
      return ChatFailure.error(
        status: status == 200 ? 500 : status, message: message, retryAfter: nil)
    }
  }
}
