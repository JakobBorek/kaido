import Carbon.HIToolbox
import Testing
import WingsuitCore

@testable import Actuation

@MainActor
struct HotkeyCenterTests {
  /// Nobody has these on a real keyboard shortcut.
  private let rare: KeyModifiers = [.control, .option, .shift, .command]
  private func rareCombo(_ key: Int) -> KeyCombo { KeyCombo(keyCode: UInt16(key), modifiers: rare) }

  @Test func namesReadLikeMenus() {
    let center = HotkeyCenter(systemShortcuts: { [] })
    #expect(center.displayName(for: .controlSpace) == "⌃Space")
    #expect(center.displayName(for: .shiftCommandEscape) == "⇧⌘Esc")
    #expect(center.displayName(for: KeyCombo(keyCode: UInt16(kVK_F5), modifiers: [])) == "F5")
    // Latin letters whatever the layout: the Mac may type Russian.
    let letter = center.displayName(
      for: KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: .command))
    #expect(letter.hasPrefix("⌘") && letter.dropFirst().allSatisfy { $0.isASCII && $0.isLetter })
  }

  @Test func theInputSourceShortcutIsFoundAndNamed() {
    let entries: [[String: Any]] = [
      [
        kHISymbolicHotKeyCode as String: kVK_Space,
        kHISymbolicHotKeyModifiers as String: controlKey,
        kHISymbolicHotKeyEnabled as String: true,
      ],
      [
        kHISymbolicHotKeyCode as String: kVK_Space, kHISymbolicHotKeyModifiers as String: cmdKey,
        kHISymbolicHotKeyEnabled as String: false,
      ],
      // Unassigned entries look like this.
      [
        kHISymbolicHotKeyCode as String: 65535, kHISymbolicHotKeyModifiers as String: 0,
        kHISymbolicHotKeyEnabled as String: true,
      ],
    ]
    let shortcuts = SystemShortcut.parse(entries, names: [:])
    #expect(
      shortcuts == [
        SystemShortcut(combo: .controlSpace, name: "Select the previous input source")
      ])
    let center = HotkeyCenter(systemShortcuts: { shortcuts })
    #expect(center.systemConflict(for: .controlSpace) == "Select the previous input source")
    #expect(center.systemConflict(for: .optionSpace) == nil)
    #expect(throws: HotkeyError.taken(by: "Select the previous input source")) {
      try center.register(.controlSpace, for: .toggleBar)
    }
  }

  @Test func theUsersOwnSettingsGiveTheName() {
    let stored: [String: [String: Any]] = [
      "64": [
        "enabled": true,
        "value": ["type": "standard", "parameters": [32, 49, 524_288]] as [String: Any],
      ],
      "60": ["enabled": false, "value": ["parameters": [32, 49, 262_144]] as [String: Any]],
      "999": ["enabled": true, "value": ["parameters": [32, 49, 1]] as [String: Any]],
    ]
    let names = SystemShortcut.names(fromSettings: stored)
    #expect(names == [.optionSpace: "Show Spotlight search"])
  }

  @Test func plainKeysAreRefused() {
    let center = HotkeyCenter(systemShortcuts: { [] })
    for modifiers in [KeyModifiers(), .shift] {
      #expect(throws: HotkeyError.invalid) {
        try center.register(
          KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: modifiers), for: .toggleBar)
      }
    }
  }

  @Test func aFailedChangeKeepsTheOldShortcut() throws {
    let center = HotkeyCenter(systemShortcuts: { [] })
    let rival = HotkeyCenter(systemShortcuts: { [] })
    let (mine, theirs) = (rareCombo(kVK_F18), rareCombo(kVK_F19))
    try rival.register(theirs, for: .toggleBar)
    try center.register(mine, for: .toggleBar)
    #expect(throws: HotkeyError.self) { try center.register(theirs, for: .toggleBar) }
    #expect(center.shortcut(for: .toggleBar) == mine)
    rival.unregister(.toggleBar)
    try center.register(theirs, for: .toggleBar)
    #expect(center.shortcut(for: .toggleBar) == theirs)
    #expect(throws: HotkeyError.taken(by: AppIdentity.name)) {
      try center.register(theirs, for: .hardKill)
    }
    center.unregister(.toggleBar)
    #expect(center.shortcut(for: .toggleBar) == nil)
  }

  @Test func theEmergencyStopIgnoresAdvisorySystemConflicts() throws {
    // The running app owns ⇧⌘Esc exclusively. Exercise Carbon registration
    // without borrowing the user's emergency stop from the app.
    let combo = rareCombo(kVK_F17)
    let center = HotkeyCenter(systemShortcuts: {
      [SystemShortcut(combo: combo, name: "something")]
    })
    try center.register(combo, for: .hardKill)
    #expect(center.shortcut(for: .hardKill) == combo)
  }
}
