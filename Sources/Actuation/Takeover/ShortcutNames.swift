import Carbon.HIToolbox
import Foundation

/// What a key is called on the user's keyboard.
@MainActor
enum ShortcutNames {
  static func name(of keyCode: UInt16) -> String {
    special[Int(keyCode)] ?? functionKeys[Int(keyCode)] ?? character(of: keyCode)?.uppercased()
      ?? "Key \(keyCode)"
  }

  /// The letter printed on the key. Layouts without Latin letters, such as Russian, have a Latin
  /// partner that macOS uses for shortcuts, and it's what the shortcut is known by.
  private static func character(of keyCode: UInt16) -> String? {
    guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
      let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    return data.withUnsafeBytes { bytes -> String? in
      guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
      var deadKeys: UInt32 = 0
      var length = 0
      var characters = [UniChar](repeating: 0, count: 4)
      let status = UCKeyTranslate(
        layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
        OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length,
        &characters)
      guard status == noErr, length > 0 else { return nil }
      let text = String(utf16CodeUnits: characters, count: length)
        .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
      return text.isEmpty ? nil : text
    }
  }

  private static let special: [Int: String] = [
    kVK_Space: "Space", kVK_Escape: "Esc", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤",
    kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←",
    kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
    kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_Help: "Help",
  ]

  nonisolated static let functionKeys: [Int: String] = [
    kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
    kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
    kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
  ]
}
