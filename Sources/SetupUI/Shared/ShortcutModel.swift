import AppKit
import Carbon.HIToolbox
import Observation
import WingsuitCore

/// Recording the shortcut that opens Wingsuit, with every way it can collide. Used by onboarding and
/// Settings.
@MainActor
@Observable
final class ShortcutModel {
  struct Problem: Equatable {
    var message: String
    /// The combination that was turned down.
    var combo: KeyCombo
  }

  private(set) var isRecording = false
  /// Modifiers held down while recording, to show what's been pressed so far.
  private(set) var held: KeyModifiers = []
  private(set) var problem: Problem?

  @ObservationIgnored private let settings: SettingsMirror
  @ObservationIgnored private let hotkeys: any HotkeyRegistering

  init(settings: SettingsMirror, hotkeys: any HotkeyRegistering) {
    self.settings = settings
    self.hotkeys = hotkeys
  }

  var combo: KeyCombo { settings.values.shortcut }
  var name: String { hotkeys.displayName(for: combo) }
  /// The macOS shortcut that uses the same keys as the chosen one.
  var systemConflict: String? { hotkeys.systemConflict(for: combo) }
  /// A free combination to offer when the chosen one collides.
  var suggestion: KeyCombo? {
    [KeyCombo.optionUp, .controlOptionUp, .controlSpace]
      .first { $0 != combo && $0 != problem?.combo && hotkeys.systemConflict(for: $0) == nil }
  }

  func name(of combo: KeyCombo) -> String { hotkeys.displayName(for: combo) }

  func startRecording() {
    guard !isRecording else { return }
    problem = nil
    held = []
    isRecording = true
    // Otherwise pressing the current shortcut would open the bar instead of being recorded.
    hotkeys.unregister(.toggleBar)
  }

  func cancelRecording() {
    guard isRecording else { return }
    isRecording = false
    held = []
    restore()
  }

  func hold(_ modifiers: KeyModifiers) {
    if isRecording { held = modifiers }
  }

  /// A key pressed while recording.
  func press(keyCode: UInt16, modifiers: KeyModifiers) {
    guard isRecording else { return }
    if keyCode == UInt16(kVK_Escape), modifiers.isEmpty { return cancelRecording() }
    // The keyboard reports fn for arrows and function keys whether or not anyone holds it.
    let pressed = KeyCombo(keyCode: keyCode, modifiers: modifiers.subtracting(.function))
    if use(pressed) {
      isRecording = false
      held = []
    }
  }

  /// Takes the combination if nothing else uses it.
  @discardableResult
  func use(_ combo: KeyCombo) -> Bool {
    if let reason = ReservedShortcuts.reason(against: combo, name: hotkeys.displayName(for: combo))
    {
      return reject(combo, reason)
    }
    if let owner = hotkeys.systemConflict(for: combo) {
      return reject(combo, "macOS uses \(name(of: combo)) for “\(owner)”.")
    }
    do {
      try hotkeys.register(combo, for: .toggleBar)
    } catch HotkeyError.taken(let owner) {
      let user = owner.map { "“\($0)”" } ?? "Another app"
      return reject(combo, "\(user) already uses \(name(of: combo)).")
    } catch {
      return reject(combo, "\(name(of: combo)) can’t be used as a shortcut.")
    }
    problem = nil
    settings.set(\.shortcut, to: combo)
    return true
  }

  private func reject(_ combo: KeyCombo, _ message: String) -> Bool {
    problem = Problem(message: message, combo: combo)
    if !isRecording { restore() }
    return false
  }

  /// Puts the working shortcut back, or the one the app falls back to when that's taken.
  private func restore() {
    guard (try? hotkeys.register(combo, for: .toggleBar)) == nil else { return }
    try? hotkeys.register(.controlOptionUp, for: .toggleBar)
  }
}

/// Combinations that would break something people do all day.
enum ReservedShortcuts {
  /// `name` is how the keys look on the user's keyboard, with Latin letters even on a Russian one, so
  /// this works on every layout.
  static func reason(against combo: KeyCombo, name: String) -> String? {
    let modifiers = combo.modifiers.subtracting(.function)
    if combo.keyCode == UInt16(kVK_Escape) {
      return modifiers == [.shift, .command]
        ? "\(name) is \(AppIdentity.name)’s emergency stop."
        : "Esc is for stopping \(AppIdentity.name)."
    }
    if modifiers.subtracting(.shift).isEmpty, !functionKeys.contains(Int(combo.keyCode)) {
      return "Add ⌃, ⌥ or ⌘. A single key would trigger while you type."
    }
    if name == "⌘D" { return "⌘D switches between voice and typing in \(AppIdentity.name)." }
    if everyday.contains(name) { return "Nearly every app uses \(name)." }
    return nil
  }

  private static let functionKeys: Set<Int> = [
    kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11,
    kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
  ]

  private static let everyday: Set<String> = Set(
    "ACVXZSOPNWQTFGHMRB,".map { "⌘\($0)" } + ["⇧⌘Z", "⇧⌘S", "⇧⌘T", "⇧⌘N", "⌘⇥", "⌘↩", "⌘⌫"])
}

extension KeyModifiers {
  init(_ flags: NSEvent.ModifierFlags) {
    self = []
    if flags.contains(.shift) { insert(.shift) }
    if flags.contains(.control) { insert(.control) }
    if flags.contains(.option) { insert(.option) }
    if flags.contains(.command) { insert(.command) }
    if flags.contains(.function) { insert(.function) }
  }
}
