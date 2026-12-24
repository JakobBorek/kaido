import AppKit
import SwiftUI
import WingsuitCore

/// The window of setup and Settings.
///
/// Wingsuit often has no menu bar, and then nobody handles ⌘V or ⌘W. The window does it itself. The
/// keys are matched with Latin letters even on a Russian layout, where no key types a "v".
final class SetupWindow: NSWindow {
  var onClose: (() -> Void)?
  /// The gallery photographs windows as they look in use, without taking the keyboard from the user.
  var posesAsActive = false

  override var isKeyWindow: Bool { posesAsActive || super.isKeyWindow }
  override var isMainWindow: Bool { posesAsActive || super.isMainWindow }
  override var canBecomeKey: Bool { !posesAsActive && super.canBecomeKey }
  override var canBecomeMain: Bool { !posesAsActive && super.canBecomeMain }

  override func sendEvent(_ event: NSEvent) {
    // A posing window is a picture. Clicks and keys that reach it do nothing.
    if !posesAsActive { super.sendEvent(event) }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if super.performKeyEquivalent(with: event) { return true }
    guard event.type == .keyDown, let command = WindowCommand(event) else { return false }
    switch command {
    case .close: performClose(nil)
    case .minimize: performMiniaturize(nil)
    default:
      guard let action = command.editingAction else { return false }
      return firstResponder?.tryToPerform(action, with: self) ?? false
    }
    return true
  }

  override func close() {
    super.close()
    onClose?()
    onClose = nil
    // A closed window's views would go on refreshing what nobody sees. Removing them ends that.
    contentViewController = nil
  }
}

/// The ⌘ shortcuts that have to work without a menu bar.
enum WindowCommand: Equatable {
  case close, minimize
  case selectAll, copy, cut, paste, undo, redo

  @MainActor init?(_ event: NSEvent, layout: LatinLayout? = .current) {
    let held = KeyModifiers(event.modifierFlags).subtracting(.function)
    guard held.contains(.command) else { return nil }
    let typed = event.charactersIgnoringModifiers?.lowercased()
    self.init(key: layout?.character(for: event.keyCode, command: true) ?? typed ?? "", held: held)
  }

  init?(key: String, held: KeyModifiers) {
    switch (key, held) {
    case ("w", .command): self = .close
    case ("m", .command): self = .minimize
    case ("a", .command): self = .selectAll
    case ("c", .command): self = .copy
    case ("x", .command): self = .cut
    case ("v", .command): self = .paste
    case ("z", .command): self = .undo
    case ("z", [.command, .shift]): self = .redo
    default: return nil
    }
  }

  var editingAction: Selector? {
    switch self {
    case .close, .minimize: nil
    case .selectAll: #selector(NSText.selectAll(_:))
    case .copy: #selector(NSText.copy(_:))
    case .cut: #selector(NSText.cut(_:))
    case .paste: #selector(NSText.paste(_:))
    case .undo: Selector(("undo:"))
    case .redo: Selector(("redo:"))
    }
  }
}
