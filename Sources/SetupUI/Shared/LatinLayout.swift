import Carbon.HIToolbox
import Foundation

/// The user's most recent keyboard layout with Latin letters: the active one, or its partner when the
/// active one has none, as on a Russian keyboard.
struct LatinLayout {
  private let data: Data

  @MainActor static var current: LatinLayout? {
    TISCopyCurrentASCIICapableKeyboardLayoutInputSource().flatMap {
      LatinLayout($0.takeRetainedValue())
    }
  }

  /// An installed layout, e.g. `com.apple.keylayout.US`. Doesn't select it.
  @MainActor static func named(_ id: String) -> LatinLayout? {
    let filter = [kTISPropertyInputSourceID: id] as CFDictionary
    let found = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
    return found?.first.flatMap(LatinLayout.init)
  }

  private init?(_ source: TISInputSource) {
    guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
      return nil
    }
    data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
  }

  /// What a key types. Some layouts switch to other letters while ⌘ is held.
  func character(for keyCode: UInt16, command: Bool = false) -> String? {
    data.withUnsafeBytes { bytes in
      guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
      var deadKeys: UInt32 = 0
      var length = 0
      var characters = [UniChar](repeating: 0, count: 4)
      let status = UCKeyTranslate(
        layout, keyCode, UInt16(kUCKeyActionDown), command ? UInt32(cmdKey >> 8) & 0xFF : 0,
        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys,
        characters.count, &length, &characters)
      guard status == noErr, length > 0 else { return nil }
      return String(utf16CodeUnits: characters, count: length).lowercased()
    }
  }
}
