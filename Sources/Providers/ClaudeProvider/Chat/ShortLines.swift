import Foundation
import WingsuitCore

/// The language of a model that was trained for this app (`research/tune`). Nobody tells it rules or tools, it knows them, and it answers
/// in lines such as `press "Mail" e5`. That's a fifth of the words to read and a third of the words to write for the same step.
///
/// Each line becomes the call another model would have made. Everything behind that stays the same, above all the check that a thing
/// is on the screen at all (`SmallModel.Reader`).
struct ShortLines {
  /// All that's left of the instructions. Has to be the same as in `make_examples.py`.
  static let system = "Kaido"

  private var rest = ""
  private var count = 0

  /// Puts calls in the place of the lines that are complete. What isn't a line of the language stays as text.
  mutating func translate(_ chunk: JSONValue) -> JSONValue {
    guard var object = chunk.objectValue, var choice = chunk["choices"]?[0]?.objectValue else {
      return chunk
    }
    var delta = choice["delta"]?.objectValue ?? [:]
    rest += delta["content"]?.stringValue ?? ""
    var lines = rest.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    rest = choice["finish_reason"]?.stringValue == nil ? lines.popLast() ?? "" : ""
    var calls: [JSONValue] = []
    var words: [String] = []
    for line in lines {
      let line = line.trimmingCharacters(in: .whitespaces)
      guard let call = Self.call(line) else {
        if !line.isEmpty { words.append(line) }
        continue
      }
      calls.append(
        .object([
          "index": .int(count),
          "function": .object([
            "name": .string(call.name),
            "arguments": .string(JSONValue.object(call.input).jsonString),
          ]),
        ]))
      count += 1
    }
    delta["content"] = words.isEmpty ? nil : .string(words.joined(separator: "\n"))
    delta["tool_calls"] = calls.isEmpty ? nil : .array(calls)
    choice["delta"] = .object(delta)
    object["choices"] = .array([.object(choice)])
    return .object(object)
  }

  static func call(_ line: String) -> (name: String, input: [String: JSONValue])? {
    if let match = line.wholeMatch(of: /(press|set) "((?:[^"\\]|\\.)*)" (e\d+)(?: (.*))?/) {
      var input: [String: JSONValue] = [
        "element": .string(String(match.2.replacing(#"\""#, with: #"""#))),
        "element_id": .string(String(match.3)),
      ]
      if match.1 == "press" { return ("ax_press", input) }
      input["text"] = .string(unfolded(match.4 ?? ""))
      return ("ax_set_value", input)
    }
    let parts = line.split(separator: " ", maxSplits: 1)
    guard let word = parts.first else { return nil }
    if word == "look", parts.count == 1 { return ("screenshot", [:]) }
    guard parts.count == 2 else { return nil }
    let what = JSONValue.string(unfolded(parts[1]))
    return switch word {
    case "open": ("open_app", ["name_or_bundle_id": what])
    case "web": ("open_url", ["url": what])
    case "key": ("key", ["text": what])
    case "type": ("type", ["text": what])
    case "scroll" where ["up", "down", "left", "right"].contains(parts[1]):
      ("scroll", ["scroll_direction": what])
    case "ask": ("ask_user", ["question": what])
    case "done": ("task_done", ["summary": what])
    default: nil
    }
  }

  /// A new line in a text is written as `\n`, because a real one ends the call.
  private static func unfolded(_ text: Substring) -> String {
    String(text.replacing(#"\n"#, with: "\n"))
  }
}
