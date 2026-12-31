import Foundation

public enum MouseButton: String, Sendable, Hashable, Codable {
  case left, right, middle
}

public enum ScrollDirection: String, Sendable, Hashable, Codable, CaseIterable {
  case up, down, left, right
}

public struct KeyModifiers: OptionSet, Sendable, Hashable, Codable {
  public var rawValue: UInt8
  public init(rawValue: UInt8) { self.rawValue = rawValue }

  public static let shift = KeyModifiers(rawValue: 1 << 0)
  public static let control = KeyModifiers(rawValue: 1 << 1)
  public static let option = KeyModifiers(rawValue: 1 << 2)
  /// `super` in the computer toolset.
  public static let command = KeyModifiers(rawValue: 1 << 3)
  public static let function = KeyModifiers(rawValue: 1 << 4)

  /// Parses names joined by `+`, as in `ctrl+shift`. Nil when any part isn't a modifier.
  public init?(names: String) {
    var result: KeyModifiers = []
    for part in names.split(separator: "+") {
      guard let modifier = KeyModifiers(name: part.trimmingCharacters(in: .whitespaces)) else {
        return nil
      }
      result.insert(modifier)
    }
    self = result
  }

  public init?(name: String) {
    switch name.lowercased() {
    case "shift": self = .shift
    case "ctrl", "control": self = .control
    case "alt", "option", "opt": self = .option
    case "super", "cmd", "command", "meta", "win": self = .command
    case "fn", "function": self = .function
    default: return nil
    }
  }

  /// The toolset's spelling, in a fixed order.
  public var names: [String] {
    var result: [String] = []
    if contains(.control) { result.append("ctrl") }
    if contains(.option) { result.append("alt") }
    if contains(.shift) { result.append("shift") }
    if contains(.command) { result.append("super") }
    if contains(.function) { result.append("fn") }
    return result
  }

  /// As in menus: ⌃⌥⇧⌘.
  public var symbols: String {
    (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
      + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
  }
}

/// One member of the `computer_toolset_20260801` toolset, as the model sent it. Positions are image
/// pixels of the last full screenshot, even right after a `zoom`.
public enum ComputerAction: Sendable, Hashable {
  case screenshot
  case zoom(region: ImageRect)
  case leftClick(at: ImagePoint?, modifiers: KeyModifiers)
  case rightClick(at: ImagePoint?, modifiers: KeyModifiers)
  case middleClick(at: ImagePoint?, modifiers: KeyModifiers)
  case doubleClick(at: ImagePoint?, modifiers: KeyModifiers)
  case tripleClick(at: ImagePoint?, modifiers: KeyModifiers)
  case leftClickDrag(from: ImagePoint, to: ImagePoint, modifiers: KeyModifiers)
  case mouseMove(to: ImagePoint)
  case leftMouseDown
  case leftMouseUp
  case cursorPosition
  case scroll(
    direction: ScrollDirection, amount: Int, at: ImagePoint?, modifiers: KeyModifiers)
  case type(text: String)
  /// `chord` is a key or combination in xdotool style: `Return`, `ctrl+s`, `super+shift+4`.
  case key(chord: String, count: Int)
  case holdKey(chord: String, duration: Duration)
  case wait(Duration)

  /// The member's name on the wire.
  public var name: String {
    switch self {
    case .screenshot: "screenshot"
    case .zoom: "zoom"
    case .leftClick: "left_click"
    case .rightClick: "right_click"
    case .middleClick: "middle_click"
    case .doubleClick: "double_click"
    case .tripleClick: "triple_click"
    case .leftClickDrag: "left_click_drag"
    case .mouseMove: "mouse_move"
    case .leftMouseDown: "left_mouse_down"
    case .leftMouseUp: "left_mouse_up"
    case .cursorPosition: "cursor_position"
    case .scroll: "scroll"
    case .type: "type"
    case .key: "key"
    case .holdKey: "hold_key"
    case .wait: "wait"
    }
  }

  public static let allNames = [
    "screenshot", "zoom", "left_click", "right_click", "middle_click", "double_click",
    "triple_click", "left_click_drag", "mouse_move", "left_mouse_down", "left_mouse_up",
    "cursor_position", "scroll", "type", "key", "hold_key", "wait",
  ]

  /// Whether the result is a picture.
  public var returnsImage: Bool {
    switch self {
    case .screenshot, .zoom: true
    default: false
    }
  }

  /// The physical input to post, with positions converted to the desktop. Nil for the actions that
  /// post nothing: `screenshot`, `zoom`, `cursor_position` and `wait`. Throws when a position lies
  /// outside the image.
  public func input(in geometry: FrameGeometry) throws(ToolInputError) -> InputAction? {
    func point(_ p: ImagePoint?) throws(ToolInputError) -> ScreenPoint? {
      guard let p else { return nil }
      return try geometry.validatedScreenPoint(for: p)
    }
    switch self {
    case .screenshot, .zoom, .cursorPosition, .wait:
      return nil
    case .leftClick(let at, let modifiers):
      return .click(.left, count: 1, at: try point(at), modifiers: modifiers)
    case .rightClick(let at, let modifiers):
      return .click(.right, count: 1, at: try point(at), modifiers: modifiers)
    case .middleClick(let at, let modifiers):
      return .click(.middle, count: 1, at: try point(at), modifiers: modifiers)
    case .doubleClick(let at, let modifiers):
      return .click(.left, count: 2, at: try point(at), modifiers: modifiers)
    case .tripleClick(let at, let modifiers):
      return .click(.left, count: 3, at: try point(at), modifiers: modifiers)
    case .leftClickDrag(let from, let to, let modifiers):
      return .drag(
        from: try geometry.validatedScreenPoint(for: from),
        to: try geometry.validatedScreenPoint(for: to), modifiers: modifiers)
    case .mouseMove(let to):
      return .move(to: try geometry.validatedScreenPoint(for: to))
    case .leftMouseDown: return .mouseDown
    case .leftMouseUp: return .mouseUp
    case .scroll(let direction, let amount, let at, let modifiers):
      return .scroll(direction, amount: amount, at: try point(at), modifiers: modifiers)
    case .type(let text): return .type(text)
    case .key(let chord, let count): return .key(chord: chord, count: count)
    case .holdKey(let chord, let duration): return .holdKey(chord: chord, duration: duration)
    }
  }
}

/// Physical input in desktop coordinates: what the actuator posts.
public enum InputAction: Sendable, Hashable {
  /// `at` nil means wherever the agent's cursor last was.
  case click(MouseButton, count: Int, at: ScreenPoint?, modifiers: KeyModifiers)
  case drag(from: ScreenPoint, to: ScreenPoint, modifiers: KeyModifiers)
  case move(to: ScreenPoint)
  case mouseDown
  case mouseUp
  /// `amount` is in wheel clicks, as in the toolset.
  case scroll(ScrollDirection, amount: Int, at: ScreenPoint?, modifiers: KeyModifiers)
  case type(String)
  case key(chord: String, count: Int)
  case holdKey(chord: String, duration: Duration)

  /// Where the action lands, when it has a position. A drag reports its start.
  public var location: ScreenPoint? {
    switch self {
    case .click(_, _, let at, _), .scroll(_, _, let at, _): at
    case .drag(let from, _, _): from
    case .move(let to): to
    default: nil
    }
  }
}

/// Which apps to close.
public struct QuitRequest: Sendable, Hashable {
  public var names: [String]
  /// Every app but those in `except`.
  public var isAll: Bool
  public var except: [String]

  public init(names: [String] = [], isAll: Bool = false, except: [String] = []) {
    self.names = names
    self.isAll = isAll
    self.except = except
  }
}

/// Everything a model can ask for: the 17 toolset members plus Wingsuit's own tools.
public enum AgentAction: Sendable, Hashable {
  case computer(ComputerAction)
  case annotate(AnnotateRequest)
  /// Moves, resizes, turns or recolours what's drawn, in place.
  case editDrawing(DrawingEdit)
  /// Shows an object in 3D, built from basic solids.
  case showModel(SpatialRequest)
  case draw(PictureRequest)
  case quitSelf
  /// Out of sight until it's called again.
  case hideSelf
  /// Hands over to dictation.
  case takeDictation
  /// The Mac's own volume, not an app's.
  case changeVolume(VolumeChange)
  case media(MediaCommand)
  /// Has software built by Codex and Claude, in the background.
  case coding(CodingRequest)
  /// The short way, without anything on the screen.
  case direct(DirectMove)
  case quitApps(QuitRequest)
  /// Nil clears everything.
  case clearAnnotations(ids: [AnnotationID]?)
  case requestReview(ReviewDeclaration)
  case say(text: String)
  case askUser(question: String)
  case openApp(name: String)
  case openURL(String)
  case axPress(AXElementID)
  case axSetValue(AXElementID, text: String)
  case switchDisplay(index: Int)
  case taskDone(summary: String)
  case findFiles(FileQuery)
  case revealInFinder(path: String)
  case attachFile(path: String, at: ImagePoint?)
  case askModel(question: String, context: String?)

  /// The tool's name on the wire.
  public var toolName: String {
    switch self {
    case .computer(let action): action.name
    case .annotate: "annotate"
    case .editDrawing: "edit_drawing"
    case .showModel: "show_3d"
    case .draw: "draw"
    case .quitSelf, .hideSelf: "quit_yourself"
    case .takeDictation: "take_dictation"
    case .changeVolume: "set_volume"
    case .media, .direct(.play): "media"
    case .coding: "coding_project"
    case .direct(.change): "mac"
    case .direct(.search): "search"
    case .direct(.go): "go_to"
    case .direct(.look): "look_at"
    case .direct(.menu): "menu"
    case .direct(.read): "read"
    case .direct(.files): "files"
    case .direct(.plan): "calendar"
    case .quitApps: "quit_app"
    case .clearAnnotations: "clear_annotations"
    case .requestReview: "request_review"
    case .say: "say"
    case .askUser: "ask_user"
    case .openApp: "open_app"
    case .openURL: "open_url"
    case .axPress: "ax_press"
    case .axSetValue: "ax_set_value"
    case .switchDisplay: "switch_display"
    case .taskDone: "task_done"
    case .findFiles: "find_files"
    case .revealInFinder: "reveal_in_finder"
    case .attachFile: "attach_file"
    case .askModel: "ask_model"
    }
  }

  /// `"computer"` for toolset members, nil for Wingsuit's own tools.
  public var toolsetName: String? {
    if case .computer = self { return ToolCodec.toolsetName }
    return nil
  }
}

public enum FileKind: String, Sendable, Hashable, Codable, CaseIterable {
  case any, pdf, image, video, audio, document, spreadsheet, presentation, archive, folder, code
}

public struct FileQuery: Sendable, Hashable, Codable {
  /// Words to look for in names and contents.
  public var text: String
  public var kind: FileKind
  /// Only files changed, added or opened in the last N days.
  public var withinDays: Int?
  /// Limits the search to a folder: a path or a name such as `Downloads`.
  public var folder: String?

  public init(text: String, kind: FileKind = .any, withinDays: Int? = nil, folder: String? = nil) {
    self.text = text
    self.kind = kind
    self.withinDays = withinDays
    self.folder = folder
  }
}
