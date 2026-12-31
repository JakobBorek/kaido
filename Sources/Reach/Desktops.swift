import CoreGraphics
import Foundation
import WingsuitCore

/// Every desktop and every window on it, also those that can't be seen. macOS knows them all; it only never says so in a header.
enum Desktops {
  struct Space: Hashable, Sendable {
    var id: UInt64
    /// Counted from 1, as Mission Control does. Nil for an app in full screen, which is a space of its own.
    var number: Int?
  }

  struct Screen: Hashable, Sendable {
    var name: String
    var current: UInt64
    /// From left to right.
    var spaces: [Space]
    var place: Int? { spaces.firstIndex { $0.id == current } }
  }

  struct Window: Hashable, Sendable {
    var id: CGWindowID
    var pid: pid_t
    var app: String
    var title: String
    var frame: CGRect
    var isOnScreen: Bool
    var spaces: [UInt64]
  }

  private static let connection: Int32? = SystemLibrary.skyLight.function(
    "CGSMainConnectionID", as: (@convention(c) () -> Int32).self)?()

  static func screens() -> [Screen] {
    guard let connection,
      let copy = SystemLibrary.skyLight.function(
        "CGSCopyManagedDisplaySpaces", as: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self),
      let all = copy(connection)?.takeRetainedValue() as? [[String: Any]]
    else { return [] }
    return screens(from: all)
  }

  /// Numbers go on from one display to the next.
  static func screens(from all: [[String: Any]]) -> [Screen] {
    var number = 0
    return all.compactMap { display in
      guard let spaces = display["Spaces"] as? [[String: Any]] else { return nil }
      let current = (display["Current Space"] as? [String: Any]).flatMap(id) ?? 0
      return Screen(
        name: display["Display Identifier"] as? String ?? "", current: current,
        spaces: spaces.compactMap { space in
          guard let id = id(space) else { return nil }
          let isDesktop = (space["type"] as? NSNumber)?.intValue == 0
          if isDesktop { number += 1 }
          return Space(id: id, number: isDesktop ? number : nil)
        })
    }
  }

  private static func id(_ space: [String: Any]) -> UInt64? {
    ((space["id64"] ?? space["ManagedSpaceID"]) as? NSNumber)?.uint64Value
  }

  static func spaces(of window: CGWindowID) -> [UInt64] {
    guard let connection,
      let copy = SystemLibrary.skyLight.function(
        "CGSCopySpacesForWindows",
        as: (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)
    else { return [] }
    // 7 is every kind of space: this one, others, and those of other users of the same screen.
    let ids = copy(connection, 7, [NSNumber(value: window)] as CFArray)?.takeRetainedValue()
    return (ids as? [NSNumber])?.map(\.uint64Value) ?? []
  }

  /// Real windows of real apps, the frontmost first. `isApp` leaves out what only runs in the background.
  static func windows(isApp: (pid_t) -> Bool) -> [Window] {
    let list =
      CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    var known: [pid_t: Bool] = [:]
    return list.compactMap { entry in
      guard entry[kCGWindowLayer as String] as? Int == 0,
        (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
        let id = entry[kCGWindowNumber as String] as? CGWindowID,
        let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
        let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
        let frame = CGRect(dictionaryRepresentation: bounds), frame.width >= 200,
        frame.height >= 120
      else { return nil }
      let isReal = known[pid] ?? isApp(pid)
      known[pid] = isReal
      guard isReal else { return nil }
      let isOnScreen = entry[kCGWindowIsOnscreen as String] as? Bool ?? false
      let title = entry[kCGWindowName as String] as? String ?? ""
      // Apps keep windows around that nobody ever sees. Those have no name or no place.
      guard isOnScreen || !title.isEmpty else { return nil }
      let spaces = spaces(of: id)
      guard isOnScreen || !spaces.isEmpty else { return nil }
      return Window(
        id: id, pid: pid, app: visible(entry[kCGWindowOwnerName as String] as? String ?? ""),
        title: title,
        frame: frame, isOnScreen: isOnScreen, spaces: spaces)
    }
  }

  /// WhatsApp has a sign in its name that nobody sees.
  static func visible(_ name: String) -> String {
    String(name.unicodeScalars.filter { $0.properties.generalCategory != .format })
  }

  /// Puts a window of this app on a desktop that isn't shown. macOS allows it for one's own.
  static func move(_ window: CGWindowID, to space: UInt64) {
    guard let connection else { return }
    SystemLibrary.skyLight.function(
      "CGSMoveWindowsToManagedSpace", as: (@convention(c) (Int32, CFArray, UInt64) -> Void).self)?(
        connection, [NSNumber(value: window)] as CFArray, space)
  }

  // MARK: The shortcuts for moving between them

  /// The numbers macOS has for its own shortcuts.
  enum Shortcut {
    static let left: Int32 = 79
    static let right: Int32 = 81
    static func desktop(_ number: Int) -> Int32? {
      (1...16).contains(number) ? 117 + Int32(number) : nil
    }
  }

  static func isEnabled(_ shortcut: Int32) -> Bool {
    SystemLibrary.skyLight.function(
      "CGSIsSymbolicHotKeyEnabled", as: (@convention(c) (Int32) -> Bool).self)?(shortcut) ?? false
  }

  static func setEnabled(_ shortcut: Int32, _ isOn: Bool) {
    _ = SystemLibrary.skyLight.function(
      "CGSSetSymbolicHotKeyEnabled", as: (@convention(c) (Int32, Bool) -> Int32).self)?(
        shortcut, isOn)
  }

  /// The keys the user has for it, in the way chords are written here. Nil when it's a key without a name.
  static func chord(_ shortcut: Int32) -> String? {
    guard
      let get = SystemLibrary.skyLight.function(
        "CGSGetSymbolicHotKeyValue",
        as: (@convention(c) (
          Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>,
          UnsafeMutablePointer<UInt32>
        ) -> Int32).self)
    else { return nil }
    var (character, code): (UInt16, UInt16) = (0, 0)
    var modifiers: UInt32 = 0
    guard get(shortcut, &character, &code, &modifiers) == 0 else { return nil }
    return chord(code: code, modifiers: CGEventFlags(rawValue: UInt64(modifiers)))
  }

  static func chord(code: UInt16, modifiers: CGEventFlags) -> String? {
    let names: [UInt16: String] = [
      123: "Left", 124: "Right", 125: "Down", 126: "Up", 18: "1", 19: "2", 20: "3", 21: "4",
      23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0", 122: "F1", 120: "F2", 99: "F3",
      118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11",
      111: "F12",
    ]
    guard let key = names[code] else { return nil }
    var parts: [String] = []
    if modifiers.contains(.maskControl) { parts.append("ctrl") }
    if modifiers.contains(.maskAlternate) { parts.append("alt") }
    if modifiers.contains(.maskShift) { parts.append("shift") }
    if modifiers.contains(.maskCommand) { parts.append("super") }
    return (parts + [key]).joined(separator: "+")
  }
}
