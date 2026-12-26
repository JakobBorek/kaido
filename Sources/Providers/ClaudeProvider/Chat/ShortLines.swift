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
    if let match = line.wholeMatch(of: /(search|play|go|menu) "((?:[^"\\]|\\.)*)"(?: (.+))?/) {
      let what = JSONValue.string(String(match.2.replacing(#"\""#, with: #"""#)))
      let place = match.3.map { JSONValue.string(String($0)) }
      switch match.1 {
      case "search":
        return ("search", ["query": what].merging(place.map { ["place": $0] } ?? [:]) { a, _ in a })
      case "play":
        return (
          "media",
          ["action": "play", "query": what].merging(place.map { ["app": $0] } ?? [:]) { a, _ in a }
        )
      case "menu":
        return ("menu", ["command": what].merging(place.map { ["app": $0] } ?? [:]) { a, _ in a })
      default: return ("go_to", ["name": what])
      }
    }
    if let call = plan(line) ?? files(line) ?? project(line) { return call }
    let parts = line.split(separator: " ", maxSplits: 1)
    guard let word = parts.first else { return nil }
    if word == "look", parts.count == 1 { return ("screenshot", [:]) }
    if line == "lock" || line == "lock screen" {
      return ("mac", ["change": .string(MacChange.lockScreen.rawValue)])
    }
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
    case "quit": ("quit_app", ["names": .array([what])])
    case "do": sound(String(parts[1])) ?? change(String(parts[1])).map { ("mac", $0) }
    default: nil
    }
  }

  /// `timer 12 "Pasta"`, `remind "Call the bank" tomorrow at 8`, `event "Lunch" Friday at 1`, `agenda Monday`, `cancel "dentist"`. When it is stands there as
  /// the user has said it: a small model can't be trusted with a calendar.
  private static func plan(_ line: String) -> (name: String, input: [String: JSONValue])? {
    if let match = line.wholeMatch(of: /timer (\d+(?:\.\d+)?)(?: "([^"]+)")?/),
      let minutes = Double(match.1)
    {
      var input: [String: JSONValue] = ["action": "timer", "minutes": .double(minutes)]
      if let name = match.2 { input["title"] = .string(String(name)) }
      return ("calendar", input)
    }
    if let match = line.wholeMatch(of: /agenda(?: (.+))?/) {
      let (start, end) = Moments.days(match.1.map(String.init) ?? "today")
      return (
        "calendar",
        ["action": "show", "start": .string(start.written), "end": .string(end.written)]
      )
    }
    // `shift "Meeting with Lena" at 4 pm`
    if let match = line.wholeMatch(of: /shift "([^"]+)" (.+)/) {
      var input: [String: JSONValue] = ["action": "change", "title": .string(String(match.1))]
      if let when = Moments.target(String(match.2)) { input["start"] = .string(when.written) }
      return ("calendar", input)
    }
    guard let match = line.wholeMatch(of: /(remind|event|cancel) "([^"]+)"(?: (.+))?/) else {
      return nil
    }
    var input: [String: JSONValue] = ["title": .string(String(match.2))]
    switch match.1 {
    case "remind": input["action"] = "add_reminder"
    case "event": input["action"] = "add_event"
    default:
      input["action"] = "remove"
      return ("calendar", input)
    }
    if let when = match.3.flatMap({ Moments.read(String($0)) }) {
      input["start"] = .string(when.time.written)
      if let often = when.repeats { input["repeat"] = .string(often.rawValue) }
    }
    return ("calendar", input)
  }

  /// `files sort "Downloads"`, `files rename "photos" "Downloads" Paris`, `files trash "installers" "Downloads"`, `files undo`.
  private static func files(_ line: String) -> (name: String, input: [String: JSONValue])? {
    if line == "files undo" { return ("files", ["action": "undo"]) }
    if let match = line.wholeMatch(of: /files sort "([^"]+)"(?: by (kind|month|year))?/) {
      let ways = ["month": "{year}-{month}", "year": "{year}"]
      let to = match.2.flatMap { ways[String($0)] } ?? "{kind}"
      return (
        "files",
        [
          "action": "move", "folder": .string(folder(match.1)), "files": ["*"], "to": .string(to),
        ]
      )
    }
    guard
      let match = line.wholeMatch(
        of: /files (rename|trash|zip|move|copy) "([^"]+)" "([^"]+)"(?: (.+))?/),
      // Which ones has to be clear. "The old ones" isn't, and all of them would be wrong.
      let patterns = FileWords.patterns(String(match.2), isLoose: true)
    else { return nil }
    var input: [String: JSONValue] = [
      "action": .string(String(match.1)), "folder": .string(folder(match.3)),
      "files": .array(patterns.map { .string($0) }),
    ]
    if let to = match.4 {
      let isName = match.1 == "rename" && !to.contains("{")
      input["to"] = .string(isName ? "\(to) {n}" : match.1 == "rename" ? String(to) : folder(to))
      if match.1 == "rename" { input["order"] = "date" }
    }
    return ("files", input)
  }

  private static func folder(_ said: Substring) -> String {
    FileWords.folder(String(said)) ?? String(said)
  }

  /// `read "notice period" contract landlord`, `build`, `build change`, `build in "flower shop"`. What's to be built is in the user's own words, so nobody
  /// has to repeat them.
  private static func project(_ line: String) -> (name: String, input: [String: JSONValue])? {
    if let match = line.wholeMatch(of: /read "([^"]*)"(?: (.+))?/) {
      var input: [String: JSONValue] = match.1.isEmpty ? [:] : ["about": .string(String(match.1))]
      // "e12" is something on the screen, and that's in what's in front anyway.
      if let file = match.2, file.wholeMatch(of: /e\d+/) == nil {
        input["file"] = .string(String(file))
      }
      return ("read", input)
    }
    if line == "build" { return ("coding_project", ["action": "start"]) }
    if let match = line.wholeMatch(of: /build in "([^"]+)"/) {
      return ("coding_project", ["action": "start", "folder": .string(String(match.1))])
    }
    guard let match = line.wholeMatch(of: /build (change|status|stop|open|continue)/) else {
      return nil
    }
    return ("coding_project", ["action": .string(String(match.1))])
  }

  /// `do volume 40`, `do volume off`, `do next song`: these have tools of their own.
  private static func sound(_ words: String) -> (name: String, input: [String: JSONValue])? {
    let songs = ["next song": "next", "previous song": "previous", "pause music": "play_pause"]
    if let action = songs[words] { return ("media", ["action": .string(action)]) }
    guard words.hasPrefix("volume ") else { return nil }
    let value = String(words.dropFirst("volume ".count))
    switch value {
    case "up": return ("set_volume", ["change": 10])
    case "down": return ("set_volume", ["change": -10])
    case "on": return ("set_volume", ["muted": false])
    case "off": return ("set_volume", ["muted": true])
    default:
      return Int(value.replacing("%", with: "").trimmingCharacters(in: .whitespaces)).map {
        ("set_volume", ["percent": .int($0)])
      }
    }
  }

  /// `do dark mode on`, `do window left Safari`, `do lock screen`.
  private static func change(_ words: String) -> [String: JSONValue]? {
    let names = MacChange.allCases.sorted { $0.name.count > $1.name.count }
    guard
      let change = names.first(where: { words == $0.name || words.hasPrefix($0.name + " ") })
    else { return nil }
    let rest = words.dropFirst(change.name.count).trimmingCharacters(in: .whitespaces)
    // "The Dock is in my way": away isn't a place, but it can hide.
    if change == .dockPosition, !["left", "bottom", "right"].contains(rest) {
      return ["change": .string(MacChange.hideDock.rawValue), "value": "on"]
    }
    var input: [String: JSONValue] = ["change": .string(change.rawValue)]
    // "Night shift warmer" is on. These know nothing in between.
    let switches: Set<MacChange> = [
      .nightShift, .trueTone, .wifi, .bluetooth, .hideDock, .dockMagnification, .stageManager,
      .darkMode,
    ]
    if switches.contains(change), !["on", "off", "toggle", "auto"].contains(rest) {
      input["value"] = "on"
      return input
    }
    guard !rest.isEmpty else { return input }
    if change == .window {
      // The place comes first, then the app it's about.
      let parts = rest.split(separator: " ").map(String.init)
      for count in [2, 1] where parts.count >= count {
        guard let place = WindowPlace(written: parts.prefix(count).joined(separator: " ")) else {
          continue
        }
        input["value"] = .string(place.rawValue)
        let app = parts.dropFirst(count).joined(separator: " ")
        if !app.isEmpty { input["app"] = .string(app) }
        return input
      }
    }
    input[change == .hideApp ? "app" : "value"] = .string(rest)
    return input
  }

  /// A new line in a text is written as `\n`, because a real one ends the call.
  private static func unfolded(_ text: Substring) -> String {
    String(text.replacing(#"\n"#, with: "\n"))
  }
}
