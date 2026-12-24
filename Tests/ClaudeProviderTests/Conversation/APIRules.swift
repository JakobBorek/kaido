import Foundation
import WingsuitCore

@testable import ClaudeProvider

/// The documented rules of the Messages API that a request can break. There's no key to try requests
/// against the real thing, so every body the tests build is checked against these.
enum APIRules {
  static func violations(in request: WireRequest) -> [String] {
    guard let body = try? JSONValue(parsing: request.body), let fields = body.objectValue else {
      return ["the body isn't a JSON object"]
    }
    var found: [String] = []
    let betas = Set(
      (request.headers["anthropic-beta"] ?? "").split(separator: ",").map(String.init))
    let isCompaction = fields["compaction"] != nil

    for key in ["temperature", "top_p", "top_k", "stop_sequences"] where fields[key] != nil {
      found.append("\(key) isn't allowed")
    }
    if fields["thinking"]?["type"]?.stringValue != "adaptive" { found.append("thinking type") }
    if fields["thinking"]?["block_binding"] != nil,
      !betas.contains("thinking-binding-controls-2026-08-01")
    {
      found.append("block_binding without its header")
    }
    if fields["stream"]?.boolValue != true { found.append("not streaming") }
    if fields["output_config"]?["effort"]?.stringValue == nil { found.append("no explicit effort") }
    if let choice = fields["tool_choice"] {
      if choice["type"]?.stringValue != "auto" { found.append("forced tool choice") }
      if fields["tools"] == nil { found.append("tool_choice without tools") }
    }
    if betas.contains("fine-grained-tool-streaming-2025-05-14") { found.append("forbidden beta") }
    if isCompaction {
      if !betas.contains("compact-2026-09-04") { found.append("compaction without its header") }
      if (fields["max_tokens"]?.intValue ?? 0) < 16_000 { found.append("too few summary tokens") }
    }
    found += toolProblems(fields["tools"]?.arrayValue ?? [])

    let markers = count(of: "cache_control", in: body)
    if markers > 4 { found.append("\(markers) cache markers") }
    if fields["system"]?.arrayValue?.last?["cache_control"] == nil { found.append("system marker") }

    let messages = fields["messages"]?.arrayValue ?? []
    if messages.isEmpty { found.append("no messages") }
    if messages.last?["role"]?.stringValue != "user" { found.append("doesn't end with the user") }
    found += messageProblems(messages, betas: betas)
    return found
  }

  private static func toolProblems(_ tools: [JSONValue]) -> [String] {
    var found: [String] = []
    var names: Set<String> = []
    for tool in tools {
      if tool["type"]?.stringValue == "computer_toolset_20260801" {
        let allowed: Set = ["type", "cache_control", "configs"]
        let extra = Set(tool.objectValue?.keys.map { $0 } ?? []).subtracting(allowed)
        if !extra.isEmpty { found.append("toolset fields \(extra)") }
        if !names.insert("computer").inserted { found.append("two toolsets") }
      } else {
        let name = tool["name"]?.stringValue ?? ""
        if name.isEmpty || !names.insert(name).inserted { found.append("tool name \(name)") }
        if tool["input_schema"]?["type"]?.stringValue != "object" { found.append("tool schema") }
      }
    }
    return found
  }

  private struct Call { var id: String, toolset: String? }

  private static func messageProblems(_ messages: [JSONValue], betas: Set<String>) -> [String] {
    var found: [String] = []
    // Consecutive messages of one role are one turn to the API.
    var turns: [(role: String, blocks: [JSONValue])] = []
    for (index, message) in messages.enumerated() {
      let role = message["role"]?.stringValue ?? ""
      let blocks = message["content"]?.arrayValue ?? []
      if blocks.isEmpty { found.append("message \(index) is empty") }
      if turns.last?.role == role {
        turns[turns.count - 1].blocks += blocks
      } else {
        turns.append((role, blocks))
      }
    }
    var ids: Set<String> = []
    var open: [Call] = []
    var summaries = 0
    for (index, turn) in turns.enumerated() {
      let types = turn.blocks.map { $0["type"]?.stringValue ?? "" }
      if turn.role == "assistant" {
        if types.contains("tool_result") || types.contains("image") {
          found.append("turn \(index): user blocks in a reply")
        }
        if types.last == "thinking", index == turns.count - 1 { found.append("ends in thinking") }
        open = []
        for block in turn.blocks where block["type"]?.stringValue == "tool_use" {
          let id = block["id"]?.stringValue ?? ""
          if !ids.insert(id).inserted { found.append("tool_use id \(id) repeats") }
          if id.isEmpty
            || id.contains(where: {
              !($0.isASCII && ($0.isLetter || $0.isNumber)) && $0 != "_" && $0 != "-"
            })
          {
            found.append("tool_use id \(id)")
          }
          if block["input"]?.objectValue == nil { found.append("input of \(id) isn't an object") }
          open.append(Call(id: id, toolset: block["toolset_name"]?.stringValue))
        }
      } else {
        found += userProblems(turn.blocks, answering: open, at: index)
        open = []
      }
      for (position, block) in turn.blocks.enumerated() {
        switch block["type"]?.stringValue {
        case "text":
          let text = block["text"]?.stringValue ?? ""
          let isBlank = !text.contains { !$0.isWhitespace }
          if text.isEmpty || (turn.role == "user" && isBlank) {
            found.append("turn \(index): empty text")
          }
        case "compaction":
          summaries += 1
          if index != 0 || position != 0 { found.append("compaction_block_misplaced") }
          if !betas.contains("compact-2026-09-04") { found.append("summary without its header") }
        default: break
        }
      }
    }
    if !open.isEmpty { found.append("calls without results at the end") }
    if summaries > 1 { found.append("\(summaries) summaries") }
    return found
  }

  private static func userProblems(
    _ blocks: [JSONValue], answering open: [Call], at index: Int
  ) -> [String] {
    var found: [String] = []
    let results = blocks.prefix { $0["type"]?.stringValue == "tool_result" }
    if blocks.dropFirst(results.count).contains(where: { $0["type"]?.stringValue == "tool_result" })
    {
      found.append("turn \(index): a result after other content")
    }
    let answered = results.map { $0["tool_use_id"]?.stringValue ?? "" }
    if answered.sorted() != open.map(\.id).sorted() {
      found.append("turn \(index): results \(answered) for calls \(open.map(\.id))")
    }
    for result in results {
      let call = open.first { $0.id == result["tool_use_id"]?.stringValue }
      if result["toolset_name"]?.stringValue != call?.toolset {
        found.append("turn \(index): toolset_name")
      }
      let content = result["content"]?.arrayValue ?? []
      if content.isEmpty { found.append("turn \(index): empty result") }
      for block in content {
        switch block["type"]?.stringValue {
        case "text":
          let text = block["text"]?.stringValue ?? ""
          if !text.contains(where: { !$0.isWhitespace }) { found.append("empty text in a result") }
        case "image":
          if result["is_error"]?.boolValue == true { found.append("a picture in a failed result") }
          if Data(base64Encoded: block["source"]?["data"]?.stringValue ?? "")?.isEmpty != false {
            found.append("a picture without data")
          }
        case let other: found.append("\(other ?? "nothing") in a result")
        }
      }
    }
    return found
  }

  private static func count(of key: String, in value: JSONValue) -> Int {
    switch value {
    case .object(let object):
      object.reduce(0) { $0 + ($1.key == key ? 1 : 0) + count(of: key, in: $1.value) }
    case .array(let array): array.reduce(0) { $0 + count(of: key, in: $1) }
    default: 0
    }
  }
}
