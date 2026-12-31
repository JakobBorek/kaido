import Foundation

/// The short way to get something done: macOS or an app is told to do it, and nobody has to find a button for it. Most of what people want
/// from a Mac can be reached like this in one step, also when it's on another desktop, behind a menu, or nowhere on the screen at all.
public enum DirectMove: Sendable, Hashable {
  /// Something about the Mac itself, such as `darkMode` to "on". `app` is only for windows; nil means the one in front.
  case change(MacChange, to: String?, app: String?)
  /// Looks for something in an app or on a website. Nil means the app in front.
  case search(String, place: String?)
  /// Plays the best match, in the player that's there when none is named.
  case play(String, app: String?)
  /// A window on any desktop, a desktop, a page of System Settings, a folder, a file, a tab of the browser.
  case go(String, kind: PlaceKind?)
  /// A command from an app's menu bar, by its name or its whole path ("File > Export…").
  case menu(String, app: String?)
  /// All the words of a document or a page at once.
  case read(ReadRequest)
  /// Files and folders, without Finder.
  case files(FileJob)
  /// Calendar, reminders and timers.
  case plan(PlanRequest)
  /// A window or a display that isn't in the picture. Nothing moves for it.
  case look(LookRequest)
}

/// Which window or display to look at.
public struct LookRequest: Sendable, Hashable {
  /// An app, the title of a window, or "display 1". Nil lists every window there is.
  public var name: String?
  /// Exactly this window, whatever it's called by now.
  public var window: UInt32?

  public init(_ name: String? = nil, window: UInt32? = nil) {
    (self.name, self.window) = (name, window)
  }
}

public enum PlaceKind: String, Sendable, Hashable, Codable, CaseIterable {
  case window, desktop, setting, folder, file, app, tab
}

/// What can be changed about the Mac without opening anything.
public enum MacChange: String, Sendable, Hashable, Codable, CaseIterable {
  case darkMode = "dark_mode"
  case nightShift = "night_shift"
  case trueTone = "true_tone"
  case brightness
  case keyboardLight = "keyboard_light"
  case wifi = "wi_fi"
  case bluetooth
  case soundOutput = "sound_output"
  case soundInput = "sound_input"
  case stayAwake = "stay_awake"
  case lockScreen = "lock_screen"
  case displayOff = "display_off"
  case sleep
  case screenSaver = "screen_saver"
  case hideDock = "hide_dock"
  case dockPosition = "dock_position"
  case dockSize = "dock_size"
  case dockMagnification = "dock_magnification"
  case stageManager = "stage_manager"
  case window
  case hideApp = "hide_app"
  case hideOthers = "hide_others"
  case missionControl = "mission_control"
  case showDesktop = "show_desktop"
  case appWindows = "app_windows"
  case screenshot
  case eject
  case emptyTrash = "empty_trash"
  case newFolder = "new_folder"
  case copyText = "copy_text"
  case shortcut

  /// What it can be set to.
  public enum Value: Sendable, Hashable {
    /// Nothing to say: it just happens.
    case none
    case onOff
    /// 0 to 100, "up" or "down".
    case percent
    case oneOf([String])
    /// A name or a text.
    case text
  }

  public var value: Value {
    switch self {
    case .darkMode: .oneOf(["on", "off", "auto"])
    case .nightShift, .trueTone, .wifi, .bluetooth, .hideDock, .dockMagnification, .stageManager:
      .onOff
    case .brightness, .keyboardLight, .dockSize: .percent
    case .dockPosition: .oneOf(["left", "bottom", "right"])
    case .window: .oneOf(WindowPlace.allCases.map(\.rawValue))
    case .screenshot: .oneOf(["screen", "window", "area", "clipboard"])
    case .soundOutput, .soundInput, .newFolder, .copyText, .shortcut: .text
    // "on", "off", or for how many minutes.
    case .stayAwake: .text
    case .lockScreen, .displayOff, .sleep, .screenSaver, .hideApp, .hideOthers, .missionControl,
      .showDesktop, .appWindows, .eject, .emptyTrash:
      .none
    }
  }

  /// "dark mode"
  public var name: String { rawValue.replacing("_", with: " ") }

  /// The value as the app understands it: "On" is "on", "70 %" is "70". Throws words that say what would fit.
  public func read(_ text: String?) throws(ToolInputError) -> String? {
    let text = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let word = text.lowercased()
    func wrong(_ reason: String) -> ToolInputError {
      .invalid(tool: "mac", field: "value", reason: "\(reason) for \(rawValue)")
    }
    switch value {
    case .none: return nil
    case .onOff:
      guard let state = Self.state(word) else { throw wrong("must be on or off") }
      return state
    case .oneOf(let names):
      if self == .darkMode, let state = Self.state(word) { return state }
      if self == .screenshot, word.isEmpty { return "screen" }
      if self == .window {
        guard let place = WindowPlace(written: word) else {
          throw wrong("must be one of \(names.joined(separator: ", "))")
        }
        return place.rawValue
      }
      guard names.contains(word) else {
        throw wrong("must be one of \(names.joined(separator: ", "))")
      }
      return word
    case .percent:
      if ["up", "down"].contains(word) { return word }
      if let state = Self.state(word) { return state == "on" ? "100" : "0" }
      let number = word.replacing("%", with: "").trimmingCharacters(in: .whitespaces)
      guard let percent = Double(number), abs(percent) <= 100 else {
        throw wrong("must be 0 to 100, up or down")
      }
      // "+10" is ten more, not ten.
      let isStep = number.hasPrefix("+") || number.hasPrefix("-")
      return (isStep && percent > 0 ? "+" : "") + String(Int(percent.rounded()))
    case .text:
      if self == .stayAwake { return word.isEmpty ? "on" : Self.state(word) ?? word }
      guard !text.isEmpty else { throw wrong("is missing") }
      return text
    }
  }

  private static func state(_ word: String) -> String? {
    switch word {
    case "on", "true", "yes", "1", "enable", "enabled", "an", "ein": "on"
    case "off", "false", "no", "0", "disable", "disabled", "aus": "off"
    case "toggle", "switch": "toggle"
    default: nil
    }
  }

  /// Reads it the way a model writes it: "dark_mode", "Dark Mode", "darkmode".
  public init?(written text: String) {
    let wanted = Self.squeezed(text)
    guard
      let match = Self.allCases.first(where: { Self.squeezed($0.rawValue) == wanted })
        ?? Self.otherNames[wanted]
    else { return nil }
    self = match
  }

  private static func squeezed(_ text: String) -> String {
    text.lowercased().filter { $0.isLetter || $0.isNumber }
  }

  private static let otherNames: [String: MacChange] = [
    "appearance": .darkMode, "theme": .darkMode, "nightmode": .darkMode,
    "screenbrightness": .brightness,
    "displaybrightness": .brightness, "keyboardbrightness": .keyboardLight,
    "keyboardbacklight": .keyboardLight, "wlan": .wifi, "output": .soundOutput,
    "speaker": .soundOutput, "audiooutput": .soundOutput, "microphone": .soundInput,
    "input": .soundInput, "audioinput": .soundInput, "caffeinate": .stayAwake,
    "keepawake": .stayAwake, "lock": .lockScreen, "screenoff": .displayOff,
    "displaysleep": .displayOff, "screensaver": .screenSaver, "autohidedock": .hideDock,
    "dockhiding": .hideDock, "dock": .hideDock, "tile": .window, "windowposition": .window,
    "expose": .appWindows, "desktop": .showDesktop, "trash": .emptyTrash, "folder": .newFolder,
    "copy": .copyText, "clipboard": .copyText, "runshortcut": .shortcut,
  ]
}

/// Where a window can be put.
public enum WindowPlace: String, Sendable, Hashable, CaseIterable {
  case left, right, top, bottom, full, center
  case topLeft = "top_left"
  case topRight = "top_right"
  case bottomLeft = "bottom_left"
  case bottomRight = "bottom_right"
  case leftThird = "left_third"
  case middleThird = "middle_third"
  case rightThird = "right_third"
  case nextDisplay = "next_display"
  case minimize, restore, fullscreen, close

  public init?(written text: String) {
    let wanted = text.lowercased().filter(\.isLetter)
    let others: [String: WindowPlace] = [
      "lefthalf": .left, "righthalf": .right, "tophalf": .top, "bottomhalf": .bottom,
      "maximize": .full, "maximise": .full, "maximized": .full, "fill": .full, "whole": .full,
      "centre": .center, "middle": .center, "otherdisplay": .nextDisplay,
      "nextscreen": .nextDisplay, "otherscreen": .nextDisplay, "minimise": .minimize,
      "unminimize": .restore, "fullscreenmode": .fullscreen,
    ]
    guard
      let match = Self.allCases.first(where: { $0.rawValue.filter(\.isLetter) == wanted })
        ?? others[wanted]
    else { return nil }
    self = match
  }
}

public enum DirectMoveError: Error, Sendable, Equatable {
  /// Nothing on this Mac has that name. `near` are names that come close; they come from apps, so they're data.
  case notFound(String, near: [String])
  /// It can't be done like this, and why, in words for the model.
  case failed(String)
  /// macOS needs a yes from the user first. `task` tells them where.
  case needsPermission(task: String)
}

/// What came of it.
public struct DirectMoveResult: Sendable, Hashable {
  /// A short sentence for the user, such as "Dark mode is on."
  public var said: String
  /// Something new is on the screen that the request may still be about, such as the results of a search.
  public var isOnlyAStep: Bool
  /// What was found, for the model: a text, or names of files. Anybody may have written it, so it never gives orders.
  public var data: String?
  /// What was found in a sentence, for when no model is there to put it into words.
  public var answer: String?
  /// What a window looks like that isn't on the screen.
  public var picture: EncodedImage?
  /// That window, with whatever can be pressed in it from here.
  public var window: SeenWindow?

  public struct SeenWindow: Sendable, Hashable {
    public var id: UInt32
    public var controls: AXSnapshot?

    public init(id: UInt32, controls: AXSnapshot? = nil) {
      (self.id, self.controls) = (id, controls)
    }
  }

  public init(
    _ said: String, isOnlyAStep: Bool = false, data: String? = nil, answer: String? = nil,
    picture: EncodedImage? = nil, window: SeenWindow? = nil
  ) {
    (self.said, self.isOnlyAStep, self.data, self.answer) = (said, isOnlyAStep, data, answer)
    (self.picture, self.window) = (picture, window)
  }
}

/// Windows and desktops that can't be seen right now.
public struct Elsewhere: Sendable, Hashable {
  public struct Window: Sendable, Hashable {
    public var app: String
    public var title: String
    /// Which desktop it's on, counted from 1. Nil when it's in full screen or minimized.
    public var desktop: Int?
    public var isMinimized: Bool
    /// On this desktop, but others are in front of it.
    public var isBehind: Bool
    /// Another display shows it. The number is the one for `switch_display`.
    public var display: Int?

    public init(
      app: String, title: String, desktop: Int? = nil, isMinimized: Bool = false,
      isBehind: Bool = false, display: Int? = nil
    ) {
      (self.app, self.title, self.desktop, self.isMinimized) = (app, title, desktop, isMinimized)
      (self.isBehind, self.display) = (isBehind, display)
    }

    /// Where it is, in a word or two.
    public var place: String {
      if isMinimized { return "minimized" }
      if let display { return "display \(display)" }
      if isBehind { return "behind others" }
      return desktop.map { "desktop \($0)" } ?? "full screen"
    }
  }

  public var desktops: Int
  /// The one in front. Nil while an app is in full screen.
  public var current: Int?
  public var windows: [Window]

  public init(desktops: Int = 1, current: Int? = 1, windows: [Window] = []) {
    (self.desktops, self.current, self.windows) = (desktops, current, windows)
  }

  /// One line for the model. Names of apps only: what the windows are called is told when somebody looks for one.
  public var line: String? {
    var parts: [String] = []
    if desktops > 1 {
      parts.append(
        "\(desktops) desktops"
          + (current.map { ", this is \($0)" } ?? ", this is a full screen app"))
    }
    var seen: Set<String> = []
    let places = windows.compactMap { window -> String? in
      let words = "\(window.app) (\(window.place))"
      return seen.insert(words).inserted ? words : nil
    }
    if !places.isEmpty {
      parts.append("open elsewhere: " + places.prefix(14).joined(separator: ", "))
    }
    return parts.isEmpty ? nil : parts.joined(separator: "; ")
  }
}

/// Does direct moves. Implemented in `Reach`.
public protocol DirectMoving: Sendable {
  func run(_ move: DirectMove) async throws -> DirectMoveResult

  /// The whole path of the menu command a name stands for, so the rules can judge its real title before it's chosen.
  func command(named name: String, app: String?) async throws -> [String]

  /// What exactly a move would throw away, for whoever is asked whether it may. Nil when there's nothing more to say.
  func describe(_ move: DirectMove) async -> String?

  func elsewhere() async -> Elsewhere

  /// Somebody has started to speak: whatever takes a moment to look up is looked up now.
  func prepare() async

  /// The app a move will bring up, by its bundle ID, so it can come up before the sentence is over. Nil when it needs none.
  func app(for move: DirectMove) -> String?
  /// The websites that open by their name, in lower case.
  var websites: [String] { get }
}

extension DirectMoving {
  public func prepare() async {}
  public func app(for move: DirectMove) -> String? { nil }
  public var websites: [String] { [] }
  public func describe(_ move: DirectMove) async -> String? { nil }
}

/// Where there's no Mac to tell anything, as in most tests.
public struct NoDirectMoves: DirectMoving {
  public init() {}
  public func run(_ move: DirectMove) async throws -> DirectMoveResult {
    throw DirectMoveError.failed("That isn't available here.")
  }
  public func command(named name: String, app: String?) async throws -> [String] {
    throw DirectMoveError.notFound(name, near: [])
  }
  public func elsewhere() async -> Elsewhere { Elsewhere() }
}
