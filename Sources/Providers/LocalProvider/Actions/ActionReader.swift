import Foundation
import WingsuitCore

/// What a small model wrote, piece by piece. Its native format becomes calls that go through
/// `ToolCodec`, like those of any other model.
enum ReaderEvent: Sendable, Hashable {
  /// One short line about what it's doing.
  case note(String)
  case call(toolset: String?, name: String, input: JSONValue)
  /// Looks like a call, but nobody can tell which. Never run, only reported back.
  case unreadable(String)
}

protocol ActionReader: Sendable {
  mutating func read(_ text: String) -> [ReaderEvent]
  /// The reply is complete. Whatever is left has to be judged now.
  mutating func finish() -> [ReaderEvent]
}

/// GUI-Owl 1.5: `Action: …`, then one `<tool_call>{"name": …, "arguments": {…}}</tool_call>`.
/// Positions are thousandths of the picture.
/// Source: Mobile-Agent-v3.5/cookbook/end2end_usage_computer.ipynb and computer_use/ in
/// https://github.com/X-PLUG/MobileAgent, read on 23 December 2026.
struct GUIOwlReader: ActionReader {
  static let opening = "<tool_call>"
  static let closing = "</tool_call>"

  let picture: PixelSize
  /// Wingsuit's own tools that were offered to the model.
  var tools: Set<String> = []
  private var buffer = ""
  private var hasNote = false
  /// Where its last action was: a drag starts there.
  private var position: (x: Double, y: Double)?

  init(picture: PixelSize, tools: Set<String> = [], position: (x: Double, y: Double)? = nil) {
    self.picture = picture
    self.tools = tools
    self.position = position
  }

  mutating func read(_ text: String) -> [ReaderEvent] {
    buffer += text
    var events: [ReaderEvent] = []
    while let start = buffer.range(of: Self.opening) {
      events += note(buffer[..<start.lowerBound])
      guard let end = buffer.range(of: Self.closing, range: start.upperBound..<buffer.endIndex)
      else {
        buffer = String(buffer[start.lowerBound...])
        return events
      }
      events += call(String(buffer[start.upperBound..<end.lowerBound]))
      buffer = String(buffer[end.upperBound...])
    }
    return events
  }

  mutating func finish() -> [ReaderEvent] {
    defer { buffer = "" }
    if let start = buffer.range(of: Self.opening) {
      // Small models forget the end mark. A complete object is still clear.
      return call(String(buffer[start.upperBound...]))
    }
    // Or both marks.
    if let brace = buffer.firstIndex(of: "{"), buffer.contains("\"arguments\"") {
      return note(buffer[..<brace]) + call(String(buffer[brace...]))
    }
    return note(buffer[...])
  }

  private mutating func note(_ text: Substring) -> [ReaderEvent] {
    guard !hasNote else { return [] }
    let lines = text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty && !$0.hasPrefix("```") && !$0.hasPrefix("<") }
    guard var line = lines.first(where: { $0.hasPrefix("Action:") }) ?? lines.first else {
      return []
    }
    if line.hasPrefix("Action:") { line.removeFirst("Action:".count) }
    line = line.trimmingCharacters(in: .whitespaces)
    guard !line.isEmpty else { return [] }
    hasNote = true
    return [.note(line)]
  }

  private mutating func call(_ text: String) -> [ReaderEvent] {
    guard let object = LooseJSON.object(in: text), let name = object["name"]?.stringValue,
      let arguments = object["arguments"]?.objectValue
    else { return [.unreadable(String(text.prefix(400)))] }
    if name != "computer_use" {
      guard tools.contains(name) else { return [.unreadable(String(text.prefix(400)))] }
      return [.call(toolset: nil, name: name, input: .object(arguments))]
    }
    return [computer(arguments) ?? .unreadable(String(text.prefix(400)))]
  }

  /// Nil when an action lacks what it needs. Guessing could click anywhere.
  private mutating func computer(_ arguments: [String: JSONValue]) -> ReaderEvent? {
    guard let raw = arguments["action"]?.stringValue else { return nil }
    let action = raw.lowercased().replacingOccurrences(of: " ", with: "_")
    func computer(_ name: String, _ input: [String: JSONValue]) -> ReaderEvent {
      .call(toolset: ToolCodec.toolsetName, name: name, input: .object(input))
    }
    switch action {
    case "click", "left_click", "right_click", "middle_click", "double_click",
      "computer_double_click", "triple_click", "mouse_move", "move":
      guard let point = point(arguments["coordinate"]) else { return nil }
      position = point
      let name =
        switch action {
        case "click": "left_click"
        case "computer_double_click": "double_click"
        case "move": "mouse_move"
        default: action
        }
      return computer(name, ["coordinate": Self.json(point)])
    case "left_click_drag", "drag":
      let start = point(arguments["coordinate1"]) ?? point(arguments["start_coordinate"])
      let end = point(arguments["coordinate2"]) ?? point(arguments["coordinate"])
      guard let end, let start = start ?? position else { return nil }
      position = end
      return computer(
        "left_click_drag", ["start_coordinate": Self.json(start), "coordinate": Self.json(end)])
    case "scroll", "hscroll":
      guard let pixels = Self.number(arguments["pixels"]), pixels.isFinite, pixels != 0 else {
        return nil
      }
      let direction =
        action == "scroll" ? (pixels > 0 ? "up" : "down") : (pixels > 0 ? "right" : "left")
      // It writes either notches of a mouse wheel or real pixels.
      let notches = abs(pixels) <= 30 ? abs(pixels) : abs(pixels) / 100
      var input: [String: JSONValue] = [
        "scroll_direction": .string(direction),
        "scroll_amount": .int(Int(min(max(notches.rounded(), 1), 20))),
      ]
      if let point = point(arguments["coordinate"]) ?? position {
        input["coordinate"] = Self.json(point)
      }
      return computer("scroll", input)
    case "type":
      guard let text = arguments["text"]?.stringValue else { return nil }
      return computer("type", ["text": .string(text)])
    case "key", "hotkey":
      guard let chord = Self.chord(arguments["keys"] ?? arguments["text"]) else { return nil }
      return computer("key", ["text": .string(chord)])
    case "wait":
      let seconds = Self.number(arguments["time"]) ?? 2
      return computer("wait", ["duration": .double(min(max(seconds, 0.5), 20))])
    case "interact", "call_user":
      let text =
        arguments["text"]?.stringValue ?? "I need you for this step. Tell me when it's done."
      return .call(toolset: nil, name: "ask_user", input: .object(["question": .string(text)]))
    case "answer":
      guard let text = arguments["text"]?.stringValue, !text.isEmpty else { return nil }
      return .call(toolset: nil, name: "task_done", input: .object(["summary": .string(text)]))
    case "terminate", "stop", "done":
      let isDone = arguments["status"]?.stringValue?.lowercased() != "failure"
      let summary = isDone ? "Done." : "I couldn't finish this on my own."
      return .call(toolset: nil, name: "task_done", input: .object(["summary": .string(summary)]))
    default: return nil
    }
  }

  // MARK: Values

  /// Thousandths of the picture become its pixels. Anything outside is an error, not a corner.
  private func point(_ value: JSONValue?) -> (x: Double, y: Double)? {
    var numbers = value?.arrayValue?.compactMap(Self.number)
    if numbers == nil, let text = value?.stringValue {
      numbers = text.split { !"0123456789.-".contains($0) }.compactMap { Double($0) }
    }
    // A box around the target has its middle.
    if let box = numbers, box.count == 4 {
      numbers = [(box[0] + box[2]) / 2, (box[1] + box[3]) / 2]
    }
    guard let numbers, numbers.count == 2, numbers.allSatisfy({ (0...1000).contains($0) }) else {
      return nil
    }
    return (
      min(numbers[0] / 1000 * Double(picture.width), Double(picture.width) - 1),
      min(numbers[1] / 1000 * Double(picture.height), Double(picture.height) - 1)
    )
  }

  private static func json(_ point: (x: Double, y: Double)) -> JSONValue {
    .array([.double(point.x), .double(point.y)])
  }

  private static func number(_ value: JSONValue?) -> Double? {
    value?.doubleValue ?? value?.stringValue.flatMap(Double.init)
  }

  private static func number(_ value: JSONValue) -> Double? { number(Optional(value)) }

  /// `["ctrl", "s"]` or `"ctrl+s"`.
  private static func chord(_ value: JSONValue?) -> String? {
    let names =
      value?.arrayValue?.compactMap(\.stringValue)
      ?? value?.stringValue.map { $0 == "+" ? [$0] : $0.split(separator: "+").map(String.init) }
    guard let names, !names.isEmpty, names.count <= 5 else { return nil }
    let keys = names.map { $0.trimmingCharacters(in: .whitespaces) }
    guard !keys.contains("") else { return names == [" "] ? "space" : nil }
    let chord = keys.map { $0.replacingOccurrences(of: "+", with: "plus") }.joined(separator: "+")
    return (try? KeyChord(chord)) == nil ? nil : chord
  }
}

/// JSON from a model that sometimes forgets a bracket.
enum LooseJSON {
  static func object(in text: String) -> [String: JSONValue]? {
    guard let start = text.firstIndex(of: "{") else { return nil }
    var closers: [Character] = []
    var result = ""
    var isInString = false
    var isEscaped = false
    for character in text[start...] {
      if isInString {
        // A line break inside a string is written wrongly, but its meaning is clear.
        if character.isNewline {
          result += "\\n"
          isEscaped = false
          continue
        }
        if isEscaped {
          isEscaped = false
        } else if character == "\\" {
          isEscaped = true
        } else if character == "\"" {
          isInString = false
        }
        result.append(character)
        continue
      }
      switch character {
      case "\"": isInString = true
      case "{": closers.append("}")
      case "[": closers.append("]")
      case "}", "]":
        guard closers.popLast() == character else { return nil }
        while let last = result.last, last.isWhitespace || last == "," { result.removeLast() }
      default: break
      }
      result.append(character)
      if closers.isEmpty { return try? JSONValue(parsing: Data(result.utf8)).objectValue }
    }
    // Cut off inside a string: nobody knows how it would have gone on.
    guard !isInString, closers.count <= 2 else { return nil }
    while let last = result.last, last.isWhitespace || last == "," { result.removeLast() }
    result += closers.reversed().map(String.init).joined()
    return try? JSONValue(parsing: Data(result.utf8)).objectValue
  }
}
