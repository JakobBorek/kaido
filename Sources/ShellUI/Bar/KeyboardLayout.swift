import AppKit
import Carbon.HIToolbox

/// Turns key codes into characters through a keyboard layout.
///
/// ⌘ shortcuts are matched through the ASCII-capable layout, not by the typed character: on a Russian,
/// Hebrew or Russian layout no key types a "d".
struct KeyboardLayout {
  private let data: Data

  /// The user's most recent layout with Latin letters. The active one, if it has them.
  @MainActor static var asciiCapable: KeyboardLayout? {
    TISCopyCurrentASCIICapableKeyboardLayoutInputSource().flatMap {
      KeyboardLayout($0.takeRetainedValue())
    }
  }

  /// An installed layout, e.g. `com.apple.keylayout.Russian`. Doesn't select it.
  @MainActor static func named(_ id: String) -> KeyboardLayout? {
    let filter = [kTISPropertyInputSourceID: id] as CFDictionary
    let found = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
    return found?.first.flatMap(KeyboardLayout.init)
  }

  private init?(_ source: TISInputSource) {
    guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
      return nil
    }
    data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
  }

  /// What the key types while ⌘ is held. Some layouts switch to other letters then.
  func commandCharacter(for keyCode: UInt16) -> String? {
    data.withUnsafeBytes { bytes in
      guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
      var deadKeys: UInt32 = 0
      var length = 0
      var characters = [UniChar](repeating: 0, count: 4)
      let status = UCKeyTranslate(
        layout, keyCode, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8) & 0xFF,
        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys,
        characters.count, &length, &characters)
      guard status == noErr, length > 0 else { return nil }
      return String(utf16CodeUnits: characters, count: length).lowercased()
    }
  }
}

/// The ⌘ shortcuts that work while the bar has the keyboard.
enum BarShortcut: Equatable {
  case toggleVoice, openSettings
  // The panel takes keys while Wingsuit isn't the active app, so no Edit menu handles these.
  case selectAll, copy, cut, paste, undo, redo

  @MainActor init?(_ event: NSEvent, layout: KeyboardLayout? = .asciiCapable) {
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard modifiers.contains(.command) else { return nil }
    let typed = event.charactersIgnoringModifiers?.lowercased()
    self.init(
      key: layout?.commandCharacter(for: event.keyCode) ?? typed ?? "", modifiers: modifiers)
  }

  init?(key: String, modifiers: NSEvent.ModifierFlags) {
    switch (key, modifiers) {
    case ("d", .command): self = .toggleVoice
    case (",", .command): self = .openSettings
    case ("a", .command): self = .selectAll
    case ("c", .command): self = .copy
    case ("x", .command): self = .cut
    case ("v", .command): self = .paste
    case ("z", .command): self = .undo
    case ("z", [.command, .shift]): self = .redo
    default: return nil
    }
  }

  /// The text command to send to the field, for the editing shortcuts.
  var editingAction: Selector? {
    switch self {
    case .toggleVoice, .openSettings: nil
    case .selectAll: #selector(NSText.selectAll(_:))
    case .copy: #selector(NSText.copy(_:))
    case .cut: #selector(NSText.cut(_:))
    case .paste: #selector(NSText.paste(_:))
    case .undo: #selector(DraftTextView.undo(_:))
    case .redo: #selector(DraftTextView.redo(_:))
    }
  }
}

/// Keys that matter while a button of the bar has the keyboard.
enum BarKey: Equatable {
  case next, previous, press, leave

  init?(_ event: NSEvent) {
    guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return nil }
    switch Int(event.keyCode) {
    case kVK_Tab: self = event.modifierFlags.contains(.shift) ? .previous : .next
    case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter: self = .press
    case kVK_Escape: self = .leave
    default: return nil
    }
  }
}
