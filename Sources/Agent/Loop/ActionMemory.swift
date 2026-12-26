import Foundation
import WingsuitCore

/// Remembers what was typed into each field since it got focus.
///
/// A secret split over several `type` calls looks harmless piece by piece, so the rules check the
/// whole text of the field.
struct TypedText: Sendable {
  private var texts: [AXElementID: String] = [:]
  /// For apps that don't say which field has focus.
  private var unknownField = ""

  private static let limit = 4000

  /// Whether something has been written in this task that's still waiting on `screen`. What was searched for isn't meant.
  func isWaiting(on screen: AXSnapshot?) -> Bool {
    guard let screen else { return !unknownField.isEmpty || texts.values.contains { !$0.isEmpty } }
    return !unknownField.isEmpty
      || screen.elements.contains { element in
        texts[element.id]?.isEmpty == false && element.role != "SearchField"
          && element.subrole != "AXSearchField"
      }
  }

  /// The field's text with this action's added. Nil when the action types nothing.
  func pending(after action: AgentAction, in field: AXElementID?) -> String? {
    switch action {
    case .computer(.type(let text)): return Self.applying(text, to: self[field])
    case .computer(.holdKey(let chord, _)):
      return self[field] + (Self.character(for: chord) ?? "")
    case .computer(.key(let chord, let count)):
      guard let character = Self.character(for: chord) else {
        return self[field].isEmpty ? nil : self[field]
      }
      return Self.applying(String(repeating: character, count: count), to: self[field])
    case .axSetValue(_, let text): return text
    default: return nil
    }
  }

  mutating func record(_ action: AgentAction, in field: AXElementID?) {
    switch action {
    case .computer(.type), .computer(.holdKey):
      self[field] = pending(after: action, in: field) ?? ""
    case .computer(.key(let chord, let count)):
      if Self.character(for: chord) != nil {
        self[field] = pending(after: action, in: field) ?? ""
      } else if ["backspace"].contains(chord.lowercased()) {
        self[field] = String(self[field].dropLast(count))
      } else if ["return", "enter", "kp_enter", "tab", "escape"].contains(chord.lowercased()) {
        // Focus usually moves on, and without an ID there's no other way to tell.
        unknownField = ""
      }
    case .axSetValue(let id, let text): texts[id] = text
    case .computer(.leftClick), .computer(.doubleClick), .computer(.tripleClick): unknownField = ""
    default: break
    }
  }

  private subscript(field: AXElementID?) -> String {
    get { field.map { texts[$0] ?? "" } ?? unknownField }
    set {
      let kept = String(newValue.suffix(Self.limit))
      if let field { texts[field] = kept } else { unknownField = kept }
    }
  }

  private static func applying(_ text: String, to existing: String) -> String { existing + text }

  /// The character a single key types, or nil for shortcuts and keys such as Tab.
  static func character(for chord: String) -> String? {
    guard let parsed = try? KeyChord(chord), parsed.entersText,
      !parsed.held.contains(.command)
    else { return nil }
    let characters = parsed.keys.compactMap { key -> String? in
      switch key {
      case .character(let c), .keypad(_, let c): return String(c)
      default: return nil
      }
    }.joined()
    guard !characters.isEmpty else { return nil }
    return parsed.held.contains(.shift) ? characters.uppercased() : characters
  }
}

/// Notices when a task is going in circles.
struct RepetitionWatch: Sendable {
  enum Advice: Sendable, Hashable {
    case none
    /// The same thing did nothing three times.
    case tryAnotherWay
    /// Another way didn't help either.
    case askUser
  }

  /// What makes two actions the same: the kind, and nearly the same place.
  private struct Footprint: Sendable {
    var kind: String
    var points: [ImagePoint] = []

    func isSame(as other: Footprint) -> Bool {
      kind == other.kind && points.count == other.points.count
        && zip(points, other.points).allSatisfy { abs($0.x - $1.x) <= 10 && abs($0.y - $1.y) <= 10 }
    }
  }

  private struct Visit: Sendable {
    var scene: String
    var footprint: Footprint
    var count: Int
  }

  private var last: Footprint?
  private var fruitless = 0
  private var warnings = 0
  /// How often each action was taken from the same screen, whether or not it did something.
  private var visits: [Visit] = []
  /// Looks in a row, with nothing done in between.
  private var looks = 0

  private static let lookLimit = 8
  private static let limit = 3
  private static let sameScreenLimit = 6
  private static let memory = 100

  /// Looking may be repeated, but not for ever: where nobody does anything, nothing new shows up.
  mutating func look() -> Advice {
    looks += 1
    guard looks % Self.lookLimit == 0 else { return .none }
    return looks > Self.lookLimit ? .askUser : .tryAnotherWay
  }

  /// It's waiting for something on purpose, so the next look may show something new.
  mutating func wait() { looks = 0 }

  /// `scene` identifies what was on screen before the action.
  mutating func record(_ action: AgentAction, hadEffect: Bool, scene: String?) -> Advice {
    looks = 0
    guard let footprint = Self.footprint(of: action) else { return .none }
    if hadEffect {
      last = nil
      fruitless = 0
    } else if let last, last.isSame(as: footprint) {
      fruitless += 1
    } else {
      last = footprint
      fruitless = 1
    }
    if fruitless >= Self.limit {
      fruitless = 0
      last = nil
      return warn()
    }
    // Opening and closing the same menu has an effect every time and still leads nowhere.
    guard let scene else { return .none }
    guard
      let index = visits.firstIndex(where: {
        $0.scene == scene && $0.footprint.isSame(as: footprint)
      })
    else {
      visits.append(Visit(scene: scene, footprint: footprint, count: 1))
      if visits.count > Self.memory { visits.removeFirst() }
      return .none
    }
    visits[index].count += 1
    guard visits[index].count == Self.sameScreenLimit else { return .none }
    visits[index].count = 0
    return warn()
  }

  private mutating func warn() -> Advice {
    warnings += 1
    return warnings > 1 ? .askUser : .tryAnotherWay
  }

  /// The user said something new, so the past doesn't count.
  mutating func reset() { self = RepetitionWatch() }

  /// Nil for looking and waiting, which may be repeated.
  private static func footprint(of action: AgentAction) -> Footprint? {
    switch action {
    case .computer(let action):
      switch action {
      case .screenshot, .zoom, .cursorPosition, .wait, .leftMouseDown, .leftMouseUp: return nil
      case .leftClick(let at, let modifiers), .rightClick(let at, let modifiers),
        .middleClick(let at, let modifiers), .doubleClick(let at, let modifiers),
        .tripleClick(let at, let modifiers):
        return Footprint(
          kind: "\(action.name) \(modifiers.rawValue)", points: at.map { [$0] } ?? [])
      case .leftClickDrag(let from, let to, _): return Footprint(kind: "drag", points: [from, to])
      case .mouseMove(let to): return Footprint(kind: "move", points: [to])
      case .scroll(let direction, _, let at, _):
        return Footprint(kind: "scroll \(direction.rawValue)", points: at.map { [$0] } ?? [])
      case .type(let text): return Footprint(kind: "type \(text.hashValue)")
      case .key(let chord, _): return Footprint(kind: "key \(chord.lowercased())")
      case .holdKey(let chord, _): return Footprint(kind: "hold \(chord.lowercased())")
      }
    case .openApp(let name): return Footprint(kind: "open \(name.lowercased())")
    case .openURL(let url): return Footprint(kind: "url \(url)")
    case .axPress(let id): return Footprint(kind: "press \(id)")
    case .axSetValue(let id, let text): return Footprint(kind: "set \(id) \(text.hashValue)")
    case .attachFile(let path, let at):
      return Footprint(kind: "attach \(path)", points: at.map { [$0] } ?? [])
    default: return nil
    }
  }
}

/// The screen reduced to what decides whether a task can simply go on after the user touched the Mac.
struct SceneFingerprint: Sendable, Hashable {
  var app: String
  var window: String
  var page: String?
  var elements: Set<String>

  init(_ snapshot: AXSnapshot) {
    app = snapshot.app.bundleID ?? snapshot.app.name
    window = Self.stableTitle(snapshot.windowTitle ?? "")
    page = snapshot.url.map { String($0.prefix { $0 != "#" }) }
    elements = Set(
      snapshot.elements.lazy.filter { !$0.label.isEmpty }.prefix(200)
        .map { "\($0.role) \($0.label)" })
  }

  /// The same app, window and page, with most of the same things in it.
  func matches(_ later: SceneFingerprint) -> Bool {
    guard app == later.app, window == later.window, page == later.page else { return false }
    let shared = elements.intersection(later.elements).count
    let all = elements.union(later.elements).count
    guard all > 0 else { return true }
    return all - shared <= 2 || Double(shared) / Double(all) >= 0.6
  }

  /// Identifies the screen for `RepetitionWatch`.
  var key: String {
    var hasher = Hasher()
    hasher.combine(self)
    return String(hasher.finalize())
  }

  /// Titles change by themselves when a document is edited or a message arrives.
  private static func stableTitle(_ title: String) -> String {
    title.replacing(/^\(\d+\)\s*/, with: "").replacing(
      /\s*[—–-]\s*(Edited|Bearbeitet|Editado|Modifié)$/, with: ""
    )
    .replacing(/^[•*●]\s*/, with: "").trimmingCharacters(in: .whitespaces)
  }
}
