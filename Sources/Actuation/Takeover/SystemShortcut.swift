import Carbon.HIToolbox
import Foundation
import WingsuitCore

/// A keyboard shortcut macOS itself uses, from System Settings → Keyboard.
struct SystemShortcut: Sendable, Equatable {
  var combo: KeyCombo
  var name: String

  /// The ones switched on right now, custom changes included.
  static func enabled() -> [SystemShortcut] {
    var list: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&list) == noErr,
      let entries = list?.takeRetainedValue() as? [[String: Any]]
    else { return [] }
    return parse(entries, names: customNames())
  }

  /// `entries` is what `CopySymbolicHotKeys` returns. It has no names, so they're looked up by
  /// combination: first in the user's own settings, then among the system's defaults.
  static func parse(
    _ entries: [[String: Any]], names: [KeyCombo: String]
  ) -> [SystemShortcut] {
    entries.compactMap { entry in
      guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
        let code = entry[kHISymbolicHotKeyCode as String] as? Int, (0..<0xFFFF).contains(code),
        let flags = entry[kHISymbolicHotKeyModifiers as String] as? Int
      else { return nil }
      let combo = KeyCombo(keyCode: UInt16(code), modifiers: KeyModifiers(carbonFlags: flags))
      guard !combo.modifiers.isEmpty || combo.isFunctionKey else { return nil }
      return SystemShortcut(
        combo: combo, name: names[combo] ?? defaults[combo] ?? "a macOS shortcut")
    }
  }

  private static func customNames() -> [KeyCombo: String] {
    let stored =
      CFPreferencesCopyAppValue(
        "AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString)
      as? [String: [String: Any]] ?? [:]
    return names(fromSettings: stored)
  }

  static func names(fromSettings stored: [String: [String: Any]]) -> [KeyCombo: String] {
    var result: [KeyCombo: String] = [:]
    for (id, entry) in stored {
      guard let number = Int(id), let name = titles[number], entry["enabled"] as? Bool == true,
        let value = entry["value"] as? [String: Any],
        let parameters = value["parameters"] as? [Int], parameters.count >= 3,
        (0..<0xFFFF).contains(parameters[1])
      else { continue }
      let combo = KeyCombo(
        keyCode: UInt16(parameters[1]),
        modifiers: KeyModifiers(CGEventFlags(rawValue: UInt64(max(0, parameters[2])))))
      result[combo] = name
    }
    return result
  }

  /// The system's numbers for its shortcuts, with the names System Settings uses.
  private static let titles: [Int: String] = [
    7: "Move focus to the menu bar", 8: "Move focus to the Dock",
    9: "Move focus to the next window", 10: "Move focus to the window toolbar",
    11: "Move focus to the floating window", 12: "Turn keyboard access on or off",
    13: "Change the way Tab moves focus", 15: "Turn zoom on or off", 17: "Zoom in",
    19: "Zoom out", 21: "Invert colors", 25: "Increase contrast", 26: "Decrease contrast",
    27: "Move focus to the next window", 28: "Save picture of screen as a file",
    29: "Copy picture of screen to the clipboard", 30: "Save picture of selected area as a file",
    31: "Copy picture of selected area to the clipboard", 32: "Mission Control",
    33: "Application windows", 36: "Show Desktop", 52: "Turn Dock hiding on or off",
    57: "Move focus to the status menus", 59: "Turn VoiceOver on or off",
    60: "Select the previous input source", 61: "Select the next input source",
    64: "Show Spotlight search", 65: "Show Finder search window", 79: "Move left a space",
    81: "Move right a space", 118: "Switch to Desktop 1", 119: "Switch to Desktop 2",
    120: "Switch to Desktop 3", 160: "Show Launchpad", 162: "Show Accessibility controls",
    163: "Show Notification Center", 164: "Dictation", 175: "Turn Do Not Disturb on or off",
    184: "Screenshot and recording options", 190: "Quick Note",
  ]

  private static let defaults: [KeyCombo: String] = [
    KeyCombo(keyCode: UInt16(kVK_Space), modifiers: .control): "Select the previous input source",
    KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.control, .option]):
      "Select the next input source",
    KeyCombo(keyCode: UInt16(kVK_Space), modifiers: .command): "Show Spotlight search",
    KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command, .option]):
      "Show Finder search window",
    KeyCombo(keyCode: UInt16(kVK_UpArrow), modifiers: .control): "Mission Control",
    KeyCombo(keyCode: UInt16(kVK_DownArrow), modifiers: .control): "Application windows",
    KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: .control): "Move left a space",
    KeyCombo(keyCode: UInt16(kVK_RightArrow), modifiers: .control): "Move right a space",
  ]
}
