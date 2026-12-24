import Carbon.HIToolbox
import Foundation
import Synchronization
import WingsuitCore

/// A key, and the modifiers it needs to make a certain character.
struct KeyStroke: Sendable, Hashable {
  var code: UInt16
  /// `.shift`, `.option`, both or none.
  var needs: KeyModifiers = []
}

/// What every key of one keyboard layout types.
struct KeyboardLayout: Sendable {
  let id: String
  /// The physical keyboard the table is for. Some keys differ between ANSI, ISO and JIS keyboards.
  let keyboardType: UInt32

  /// By modifiers, then by key code. Dead keys are listed with the accent they put on.
  private var outputs: [KeyModifiers: [String]] = [:]
  private var deadKeys: Set<KeyStroke> = []
  /// The simplest way to type each character with one press.
  private var strokes: [Character: KeyStroke] = [:]
  /// Whether the layout types other letters while ⌘ is held. Russian, Russian or Greek switch to
  /// Latin ones, "Dvorak – QWERTY ⌘" to QWERTY, and that's what apps see.
  private var commandSwitchesLetters = false

  /// Every combination that's ever looked up, the simplest first.
  private static let levels: [KeyModifiers] = [
    [], .shift, .option, [.shift, .option], .command, [.command, .shift], .control,
  ]

  /// The keys that type characters: the main block without Return and Tab, plus two JIS keys. The
  /// keypad is left out, so a digit is found in the number row.
  private static let typingKeys: [UInt16] =
    (0x00...0x32).filter { $0 != 0x24 && $0 != 0x30 } + [0x5D, 0x5E]

  /// Reads the system's own description of a layout (`kTISPropertyUnicodeKeyLayoutData`).
  init?(id: String, data: Data, keyboardType: UInt32) {
    self.id = id
    self.keyboardType = keyboardType
    let isRead = data.withUnsafeBytes { bytes -> Bool in
      guard bytes.count >= MemoryLayout<UCKeyboardLayout>.size,
        let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self)
      else { return false }
      for level in Self.levels {
        var row = [String](repeating: "", count: 0x80)
        for code in Self.typingKeys {
          var output = Self.translate(code, level, layout, keyboardType, showsDeadKeys: false)
          if output.isDead {
            output = Self.translate(code, level, layout, keyboardType, showsDeadKeys: true)
            deadKeys.insert(KeyStroke(code: code, needs: level))
          }
          row[Int(code)] = output.text
        }
        outputs[level] = row
      }
      return true
    }
    guard isRead else { return nil }
    collectStrokes()
  }

  /// A layout given as text, one string per level with one character per entry of `codes`.
  fileprivate init(id: String, codes: [UInt16], plain: String, shifted: String) {
    self.id = id
    keyboardType = UInt32(LMGetKbdType())
    let rows: [(KeyModifiers, String)] = [([], plain), (.shift, shifted)]
    for (level, characters) in rows {
      var row = [String](repeating: "", count: 0x80)
      for (code, character) in zip(codes, characters) { row[Int(code)] = String(character) }
      outputs[level] = row
    }
    outputs[.command] = outputs[[]]
    collectStrokes()
  }

  private mutating func collectStrokes() {
    for level in Self.levels where level.isDisjoint(with: .shortcut) {
      for code in Self.typingKeys {
        let stroke = KeyStroke(code: code, needs: level)
        guard let character = outputs[level]?[Int(code)].onlyCharacter,
          !character.isControl, strokes[character] == nil, !deadKeys.contains(stroke)
        else { continue }
        strokes[character] = stroke
      }
    }
    commandSwitchesLetters = Self.typingKeys.contains { code in
      guard let plain = output(of: code)?.onlyCharacter, plain.isLetter,
        let withCommand = output(of: code, with: .command)?.onlyCharacter
      else { return false }
      return withCommand.isLetter && withCommand != plain
    }
  }

  /// What a key types with these modifiers held. Nil when nothing or when it isn't known.
  func output(of code: UInt16, with modifiers: KeyModifiers = []) -> String? {
    guard let row = outputs[modifiers], row.indices.contains(Int(code)) else { return nil }
    return row[Int(code)].isEmpty ? nil : row[Int(code)]
  }

  /// The one key press that types this character. Dead keys don't count: they type nothing yet.
  func stroke(typing character: Character) -> KeyStroke? { strokes[character] }

  /// The key to press for a shortcut such as ⌘S, and the modifiers it needs besides `held`.
  func stroke(forShortcut character: Character, holding held: KeyModifiers) -> KeyStroke? {
    if held.contains(.command) {
      if let code = key(typing: character, with: .command) { return KeyStroke(code: code) }
      if commandSwitchesLetters, let code = key(typing: character, with: [.command, .shift]) {
        return KeyStroke(code: code, needs: .shift)
      }
    } else if held.contains(.control), let letter = character.asciiValue,
      (97...122).contains(letter)
    {
      // ⌃C types the control character that terminals wait for.
      let control = Character(UnicodeScalar(letter & 0x1F))
      if let code = key(typing: control, with: .control) { return KeyStroke(code: code) }
    }
    if let stroke = strokes[character] { return stroke }
    // A dead key is as good as any other in a shortcut.
    for level in Self.levels where level.isDisjoint(with: .shortcut) {
      if let code = key(typing: character, with: level) {
        return KeyStroke(code: code, needs: level)
      }
    }
    return nil
  }

  private func key(typing character: Character, with modifiers: KeyModifiers) -> UInt16? {
    guard let row = outputs[modifiers] else { return nil }
    let wanted = String(character)
    return Self.typingKeys.first { row[Int($0)] == wanted }
  }

  private static func translate(
    _ code: UInt16, _ modifiers: KeyModifiers, _ layout: UnsafePointer<UCKeyboardLayout>,
    _ keyboardType: UInt32, showsDeadKeys: Bool
  ) -> (text: String, isDead: Bool) {
    var carbon = 0
    if modifiers.contains(.command) { carbon |= cmdKey }
    if modifiers.contains(.shift) { carbon |= shiftKey }
    if modifiers.contains(.option) { carbon |= optionKey }
    if modifiers.contains(.control) { carbon |= controlKey }
    var deadKeyState: UInt32 = 0
    var length = 0
    var units = [UniChar](repeating: 0, count: 8)
    let status = UCKeyTranslate(
      layout, code, UInt16(kUCKeyActionDown), UInt32(carbon >> 8) & 0xFF, keyboardType,
      showsDeadKeys ? OptionBits(kUCKeyTranslateNoDeadKeysMask) : 0, &deadKeyState, units.count,
      &length, &units)
    guard status == noErr else { return ("", false) }
    return (String(decoding: units.prefix(length), as: UTF16.self), deadKeyState != 0)
  }

  /// The U.S. layout, for when the system has nothing better to offer.
  static let us = KeyboardLayout(
    id: "us",
    codes: [
      0x00, 0x0B, 0x08, 0x02, 0x0E, 0x03, 0x05, 0x04, 0x22, 0x26, 0x28, 0x25, 0x2E, 0x2D, 0x1F,
      0x23,
      0x0C, 0x0F, 0x01, 0x11, 0x20, 0x09, 0x0D, 0x07, 0x10, 0x06, 0x1D, 0x12, 0x13, 0x14, 0x15,
      0x17,
      0x16, 0x1A, 0x1C, 0x19, 0x1B, 0x18, 0x21, 0x1E, 0x2A, 0x29, 0x27, 0x2B, 0x2F, 0x2C, 0x32,
      0x31,
    ],
    plain: "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./` ",
    shifted: "ABCDEFGHIJKLMNOPQRSTUVWXYZ)!@#$%^&*(_+{}|:\"<>?~ ")
}

extension String {
  fileprivate var onlyCharacter: Character? { count == 1 ? first : nil }
}

/// The layout the user types with, and the Latin one behind it.
///
/// An Russian layout has no "s", but ⌘S works on it: apps then read the key as a Latin layout would.
/// Shortcuts go by the active layout first, because it decides what an app sees, and by the Latin
/// one for everything it doesn't have.
struct Keyboard: Sendable {
  var active: KeyboardLayout
  /// The most recently used layout with Latin letters. The same as `active` unless that has none.
  var latin: KeyboardLayout

  init(active: KeyboardLayout, latin: KeyboardLayout? = nil) {
    self.active = active
    self.latin = latin ?? active
  }

  /// The key for a shortcut and the modifiers it needs besides `held`. Nil when no key has the
  /// character.
  func stroke(forShortcut character: Character, holding held: KeyModifiers) -> KeyStroke? {
    // ⌘S and ⌘s are the same thing. Only a ⇧ that's asked for by name counts.
    let character = String(character).lowercased().first ?? character
    for layout in [active, latin, .us] {
      guard var stroke = layout.stroke(forShortcut: character, holding: held) else { continue }
      // French keyboards have the digits on ⇧. Apps take ⌘& for ⌘1 there, and ⇧⌘3 would be a
      // screenshot.
      if character.isASCII, character.isNumber { stroke.needs.remove(.shift) }
      return stroke
    }
    return nil
  }

  /// The key press that puts a character into a text, whatever layout is active.
  ///
  /// The event carries the character itself. The key code matters to games, remote desktops and
  /// virtual machines, so it's the right one wherever a key for the character exists. Characters
  /// that need ⌥ go without: ⌥ and a key can mean a command.
  func typing(_ character: Character) -> (key: KeyPress, needsShift: Bool) {
    guard let stroke = active.stroke(typing: character) ?? latin.stroke(typing: character),
      stroke.needs.isSubset(of: .shift)
    else { return (KeyPress(KeyPress.neutralCode, text: String(character)), false) }
    return (KeyPress(stroke.code, text: String(character)), stroke.needs == .shift)
  }

  /// The key press for a character asked for by name, e.g. `a`, `shift+a` or `question`.
  ///
  /// The plain key when the active layout has it. Otherwise the Latin key, with the text it should
  /// type written into the event.
  func press(_ character: Character, holdingShift: Bool) -> (key: KeyPress, needs: KeyModifiers) {
    let extra: KeyModifiers = holdingShift ? .shift : []
    if let stroke = active.stroke(typing: character) {
      return (KeyPress(stroke.code), stroke.needs.union(extra))
    }
    guard let stroke = latin.stroke(typing: character), stroke.needs.isSubset(of: .shift)
    else { return (KeyPress(KeyPress.neutralCode, text: String(character)), []) }
    let needs = stroke.needs.union(extra)
    let text = latin.output(of: stroke.code, with: needs) ?? String(character)
    return (KeyPress(stroke.code, text: text), needs)
  }
}

protocol KeyboardProviding: Sendable {
  func current() async -> Keyboard
}

/// Knows the user's layouts and notices when they switch.
///
/// The system's functions for this may only be called on the main thread, and every key press needs
/// the answer. So the tables are read once per switch and kept.
final class SystemKeyboard: KeyboardProviding {
  static let shared = SystemKeyboard()

  private let cached = Mutex<Keyboard?>(nil)

  /// Reads the layouts right away when called on the main thread, so the first key press is fast.
  func prepare() {
    if Thread.isMainThread {
      _ = MainActor.assumeIsolated { start() }
    } else {
      Task { @MainActor in start() }
    }
  }

  func current() async -> Keyboard {
    if let keyboard = cached.withLock({ $0 }) { return keyboard }
    return await start()
  }

  @MainActor @discardableResult
  private func start() -> Keyboard {
    if let keyboard = cached.withLock({ $0 }) { return keyboard }
    let observer = Observer { [weak self] in _ = self?.read() }
    self.observer = observer
    let center = DistributedNotificationCenter.default()
    for name in [
      kTISNotifySelectedKeyboardInputSourceChanged, kTISNotifyEnabledKeyboardInputSourcesChanged,
    ] {
      guard let name else { continue }
      // Wingsuit is hardly ever the frontmost app, and apps in the background normally get these
      // notifications only when they come to the front.
      center.addObserver(
        observer, selector: #selector(Observer.layoutChanged),
        name: Notification.Name(name as String), object: nil,
        suspensionBehavior: .deliverImmediately)
    }
    return read()
  }

  @MainActor private var observer: Observer?

  @MainActor @discardableResult
  private func read() -> Keyboard {
    let active = Self.layout(TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue())
    let latin = Self.layout(
      TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue())
    let keyboard = Keyboard(active: active ?? latin ?? .us, latin: latin ?? .us)
    cached.withLock { $0 = keyboard }
    return keyboard
  }

  /// Any layout macOS has, whether or not the user has switched it on.
  @MainActor
  static func installedLayout(id: String, keyboardType: UInt32? = nil) -> KeyboardLayout? {
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    let found = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
    return layout(found?.first, keyboardType: keyboardType)
  }

  @MainActor
  private static func layout(
    _ source: TISInputSource?, keyboardType: UInt32? = nil
  ) -> KeyboardLayout? {
    guard let source,
      let idPointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID),
      let dataPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return nil }
    let id = Unmanaged<CFString>.fromOpaque(idPointer).takeUnretainedValue() as String
    let data = Unmanaged<CFData>.fromOpaque(dataPointer).takeUnretainedValue() as Data
    return KeyboardLayout(id: id, data: data, keyboardType: keyboardType ?? UInt32(LMGetKbdType()))
  }

  @MainActor private final class Observer: NSObject {
    private let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @objc func layoutChanged() { action() }
  }
}
