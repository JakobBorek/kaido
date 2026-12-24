import Foundation
import Testing
import WingsuitCore

@testable import Actuation

@Suite struct KeyNameTests {
  /// The names xdotool users write, with the key each has to press on a U.S. keyboard.
  @Test(
    arguments: [
      ("Return", 0x24), ("Enter", 0x24), ("KP_Enter", 0x4C), ("Tab", 0x30), ("Escape", 0x35),
      ("Esc", 0x35), ("BackSpace", 0x33), ("Delete", 0x75), ("Home", 0x73), ("End", 0x77),
      ("Page_Up", 0x74), ("Prior", 0x74), ("Page_Down", 0x79), ("Next", 0x79), ("PageDown", 0x79),
      ("pgdn", 0x79), ("Left", 0x7B), ("Right", 0x7C), ("Down", 0x7D), ("Up", 0x7E),
      ("ArrowLeft", 0x7B), ("Insert", 0x72), ("Help", 0x72), ("Menu", 0x6E), ("Num_Lock", 0x47),
      ("Print", 0x69), ("Scroll_Lock", 0x6B), ("Pause", 0x71), ("F1", 0x7A), ("F2", 0x78),
      ("F3", 0x63), ("F4", 0x76), ("F5", 0x60), ("F6", 0x61), ("F7", 0x62), ("F8", 0x64),
      ("F9", 0x65), ("F10", 0x6D), ("F11", 0x67), ("F12", 0x6F), ("F13", 0x69), ("F14", 0x6B),
      ("F15", 0x71), ("F16", 0x6A), ("F17", 0x40), ("F18", 0x4F), ("F19", 0x50), ("F20", 0x5A),
      ("f5", 0x60), ("KP_0", 0x52), ("KP_7", 0x59), ("KP_8", 0x5B), ("KP_9", 0x5C),
      ("KP_Add", 0x45), ("KP_Subtract", 0x4E), ("KP_Multiply", 0x43), ("KP_Divide", 0x4B),
      ("KP_Decimal", 0x41), ("KP_Equal", 0x51), ("KP_Home", 0x73), ("KP_Down", 0x7D),
      ("space", 0x31), ("minus", 0x1B), ("equal", 0x18), ("bracketleft", 0x21),
      ("bracketright", 0x1E), ("semicolon", 0x29), ("apostrophe", 0x27), ("grave", 0x32),
      ("backslash", 0x2A), ("comma", 0x2B), ("period", 0x2F), ("slash", 0x2C), ("quoteleft", 0x32),
    ] as [(String, Int)])
  func pressesOneKey(_ name: String, _ code: Int) async throws {
    #expect(try await Rig().log(.key(chord: name, count: 1)) == "\(code)+ \(code)-")
  }

  @Test(arguments: [
    ("ctrl", [ModifierKey.leftControl]), ("Control_L", [.leftControl]),
    ("Control_R", [.rightControl]), ("alt", [.leftOption]), ("option", [.leftOption]),
    ("Alt_R", [.rightOption]), ("ISO_Level3_Shift", [.rightOption]), ("shift", [.leftShift]),
    ("Shift_R", [.rightShift]), ("super", [.leftCommand]), ("cmd", [.leftCommand]),
    ("command", [.leftCommand]), ("Super_L", [.leftCommand]), ("Super_R", [.rightCommand]),
    ("Meta_L", [.leftCommand]), ("win", [.leftCommand]), ("fn", [.function]),
    ("hyper", [.leftControl, .leftOption, .leftShift, .leftCommand]),
  ])
  func modifierNames(_ name: String, _ keys: [ModifierKey]) throws {
    #expect(try KeyChord(name).modifiers == keys)
  }

  /// Every modifier `KeyModifiers` knows has to work in a combination too.
  @Test func modifierNamesAgreeWithTheContract() throws {
    for name in [
      "shift", "ctrl", "control", "alt", "option", "opt", "super", "cmd", "command", "meta", "win",
      "fn", "function",
    ] {
      #expect(try KeyChord(name).held == KeyModifiers(name: name))
    }
  }

  @Test(arguments: [
    ("XF86AudioRaiseVolume", MediaKey.volumeUp), ("XF86AudioLowerVolume", .volumeDown),
    ("XF86AudioMute", .mute), ("XF86AudioPlay", .playPause), ("XF86AudioPause", .playPause),
    ("XF86AudioNext", .nextTrack), ("XF86AudioPrev", .previousTrack),
    ("XF86AudioForward", .fastForward), ("XF86AudioRewind", .rewind),
    ("XF86MonBrightnessUp", .brightnessUp), ("XF86MonBrightnessDown", .brightnessDown),
    ("XF86KbdBrightnessUp", .keyboardLightUp), ("XF86KbdBrightnessDown", .keyboardLightDown),
    ("XF86KbdLightOnOff", .keyboardLightToggle), ("XF86Eject", .eject), ("volume_up", .volumeUp),
    ("MediaPlayPause", .playPause),
  ])
  func mediaKeys(_ name: String, _ key: MediaKey) throws {
    #expect(try KeyChord(name).keys == [.media(key)])
  }

  /// A character is found under its X11 name, and the name is matched exactly: X11 tells `Agrave`
  /// from `agrave`.
  @Test(
    arguments: [
      ("eacute", "é"), ("Agrave", "À"), ("agrave", "à"), ("ssharp", "ß"), ("EuroSign", "€"),
      ("sterling", "£"), ("section", "§"), ("Greek_alpha", "α"), ("Greek_ALPHA", "Α"),
      ("Cyrillic_ya", "я"), ("hebrew_shin", "ש"), ("ccedilla", "ç"),
      ("endash", "–"), ("ellipsis", "…"), ("U20AC", "€"), ("U1F600", "😀"), ("hyphen", "-"),
      ("PERIOD", "."), ("dot", "."), ("tilde", "~"),
    ] as [(String, Character)])
  func characterNames(_ name: String, _ character: Character) throws {
    #expect(try KeyChord(name).keys == [.character(character)])
  }

  @Test(arguments: [
    "", "foo", "ctrl+", "ctrl+foo", "+s", "a++b", "cmd-s", "Down Down", "F21", "F0", "XF86Send",
    "ctrl s", "U110000", "U0007", "Caps_Lock", "⌘", "⌘+s", "⏎", "\u{1B}", "\n",
  ])
  func whatIsNoKeyIsRefusedBeforeAnythingIsPosted(_ chord: String) async throws {
    let rig = Rig()
    let error = await #expect(throws: ActuationError.self) {
      try await rig.run(.key(chord: chord, count: 1))
    }
    guard case .unknownKey = error else {
      Issue.record("\(chord) gave \(String(describing: error))")
      return
    }
    #expect(rig.sink.events.isEmpty)
  }

  @Test func theErrorNamesThePartThatIsWrong() {
    #expect(throws: ActuationError.unknownKey("foo")) { try KeyChord("ctrl+shift+foo") }
  }

  @Test func everyNameInTheTableCanBePressed() async throws {
    let rig = Rig()
    for name in KeyNames.all.keys {
      #expect(try await !rig.run(.key(chord: name, count: 1)).isEmpty, "\(name)")
    }
    #expect(stillPressed(after: rig.sink.events).isEmpty)
  }

  @Test func theX11TableIsComplete() {
    #expect(Keysyms.table.count > 1000)
    #expect(Keysyms.table.values.allSatisfy { !Character($0).isControl })
  }
}

@Suite struct KeyboardLayoutTests {
  @Test func findsTheSimplestKeyForACharacter() async throws {
    let us = try await Layouts.named("US")
    #expect(us.stroke(typing: "a") == KeyStroke(code: 0))
    #expect(us.stroke(typing: "A") == KeyStroke(code: 0, needs: .shift))
    #expect(us.stroke(typing: "1") == KeyStroke(code: 18), "the number row, not the keypad")
    #expect(us.stroke(typing: "å") == KeyStroke(code: 0, needs: .option))
    #expect(us.stroke(typing: "Å") == KeyStroke(code: 0, needs: [.shift, .option]))
    #expect(us.stroke(typing: "ы") == nil)
    #expect(us.output(of: 0x24) == nil, "Return types no character")
  }

  @Test func symbolsThatNeedShiftOrOption() async throws {
    let german = try await Layouts.named("German")
    #expect(german.stroke(typing: "/") == KeyStroke(code: 26, needs: .shift))
    #expect(german.stroke(typing: "@") == KeyStroke(code: 37, needs: .option))
    #expect(german.stroke(typing: "{") == KeyStroke(code: 28, needs: .option))
    #expect(german.stroke(typing: "\\") == KeyStroke(code: 26, needs: [.shift, .option]))
    let french = try await Layouts.named("French")
    #expect(french.stroke(typing: "7") == KeyStroke(code: 26, needs: .shift))
    #expect(french.stroke(typing: "é") == KeyStroke(code: 19))
  }

  @Test func deadKeysTypeNothingButWorkInShortcuts() async throws {
    let portuguese = try await Layouts.named("Portuguese")
    #expect(portuguese.stroke(typing: "´")?.code != 30)
    #expect(portuguese.stroke(forShortcut: "´", holding: .command)?.code == 30)
    let international = try await Layouts.named("USInternational-PC")
    #expect(international.stroke(typing: "'") == nil)
    #expect(international.stroke(forShortcut: "'", holding: .command) == KeyStroke(code: 39))
    // Typed as text, it brings its own character and no dead key is touched.
    let typed = Keyboard(active: international).typing("'")
    #expect(typed.key.text == "'")
  }

  @Test func theBuiltInLayoutMatchesTheSystems() async throws {
    let system = try await Layouts.named("US")
    for scalar in UInt8(ascii: " ")...UInt8(ascii: "~") {
      let character = Character(UnicodeScalar(scalar))
      #expect(KeyboardLayout.us.stroke(typing: character) == system.stroke(typing: character))
    }
  }

  @Test func brokenLayoutDataIsRefused() {
    #expect(KeyboardLayout(id: "x", data: Data(), keyboardType: 40) == nil)
    #expect(KeyboardLayout(id: "x", data: Data([1, 2, 3]), keyboardType: 40) == nil)
  }

  @Test func everyInstalledLayoutCanBeRead() async throws {
    for name in ["US", "ABC", "German", "French", "Russian", "Portuguese", "Thai"] {
      for type in [Layouts.ansi, Layouts.iso, 42] {
        #expect(try await Layouts.named(name, type: type).stroke(typing: " ")?.code == 49)
      }
    }
  }

  /// The layout that's active on this Mac right now, whichever it is.
  @Test func theActiveLayoutIsReadAndKept() async {
    let first = await SystemKeyboard.shared.current()
    #expect(first.latin.stroke(typing: "s") != nil)
    #expect(first.stroke(forShortcut: "s", holding: .command) != nil)
    let again = await SystemKeyboard.shared.current()
    #expect(again.active.id == first.active.id || !again.active.id.isEmpty)
  }
}
