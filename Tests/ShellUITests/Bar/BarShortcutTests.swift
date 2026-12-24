import AppKit
import Carbon.HIToolbox
import Testing
import WingsuitCore

@testable import ShellUI

@MainActor
struct BarShortcutTests {
  nonisolated static let layouts = ["US", "Russian", "Portuguese", "German", "Hebrew", "Greek"]

  /// ⌘ chords are matched by key code through the layout, so the character in the event (a Russian
  /// letter here) doesn't matter.
  @Test(arguments: layouts)
  func shortcutsWorkOnEveryLayout(name: String) throws {
    let layout = try #require(
      KeyboardLayout.named("com.apple.keylayout.\(name)"), "\(name) isn't installed")
    func shortcut(_ code: Int, _ modifiers: NSEvent.ModifierFlags = .command) -> BarShortcut? {
      BarShortcut(key(code, "в", modifiers), layout: layout)
    }
    #expect(shortcut(kVK_ANSI_D) == .toggleVoice)
    #expect(shortcut(kVK_ANSI_Comma) == .openSettings)
    #expect(shortcut(kVK_ANSI_A) == .selectAll)
    #expect(shortcut(kVK_ANSI_C) == .copy)
    #expect(shortcut(kVK_ANSI_X) == .cut)
    #expect(shortcut(kVK_ANSI_V) == .paste)
    // German swaps Y and Z. The letter on the key counts, not its place.
    let undo = name == "German" ? kVK_ANSI_Y : kVK_ANSI_Z
    #expect(shortcut(undo) == .undo)
    #expect(shortcut(undo, [.command, .shift]) == .redo)
  }

  @Test func layoutsWithOtherLettersUnderCommandAreRespected() throws {
    let french = try #require(KeyboardLayout.named("com.apple.keylayout.French"))
    #expect(BarShortcut(key(kVK_ANSI_Q, "a", .command), layout: french) == .selectAll)
    let dvorak = try #require(KeyboardLayout.named("com.apple.keylayout.Dvorak"))
    #expect(BarShortcut(key(kVK_ANSI_H, "d", .command), layout: dvorak) == .toggleVoice)
    let mixed = try #require(KeyboardLayout.named("com.apple.keylayout.DVORAK-QWERTYCMD"))
    #expect(BarShortcut(key(kVK_ANSI_D, "e", .command), layout: mixed) == .toggleVoice)
  }

  @Test func theCurrentLayoutAlwaysHasALatinOne() throws {
    let layout = try #require(KeyboardLayout.asciiCapable)
    #expect((0..<50).contains { layout.commandCharacter(for: $0) == "d" })
  }

  @Test func otherModifiersAreOtherShortcuts() {
    #expect(BarShortcut(key: "d", modifiers: []) == nil)
    #expect(BarShortcut(key: "d", modifiers: [.command, .shift]) == nil)
    #expect(BarShortcut(key: "d", modifiers: [.command, .option]) == nil)
    #expect(BarShortcut(key: "q", modifiers: .command) == nil)
    #expect(BarShortcut(key(kVK_ANSI_D, "d", []), layout: .asciiCapable) == nil)
  }

  @Test func capsLockAndTheFunctionFlagDoNotMatter() throws {
    let layout = try #require(KeyboardLayout.named("com.apple.keylayout.US"))
    let event = key(kVK_ANSI_D, "D", [.command, .capsLock, .function])
    #expect(BarShortcut(event, layout: layout) == .toggleVoice)
  }

  @Test func theKeysOfAFocusedButton() {
    #expect(BarKey(key(kVK_Tab, "\t")) == .next)
    #expect(BarKey(key(kVK_Tab, "\u{19}", .shift)) == .previous)
    #expect(BarKey(key(kVK_Space, " ")) == .press)
    #expect(BarKey(key(kVK_Return, "\r")) == .press)
    #expect(BarKey(key(kVK_ANSI_KeypadEnter, "\u{3}")) == .press)
    #expect(BarKey(key(kVK_Escape, "\u{1B}")) == .leave)
    #expect(BarKey(key(kVK_ANSI_A, "a")) == nil)
    #expect(BarKey(key(kVK_Tab, "\t", .control)) == nil)
  }
}

@MainActor
func key(
  _ code: Int, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [],
  isRepeat: Bool = false, window: Int = 0
) -> NSEvent {
  NSEvent.keyEvent(
    with: .keyDown, location: .zero, modifierFlags: modifiers,
    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window, context: nil,
    characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat,
    keyCode: UInt16(code))!
}
