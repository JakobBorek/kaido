/// The names keys go by: X11's, which xdotool uses, and what people call them on a Mac.
package enum KeyNames {
  /// Nil when no key has the name.
  package static func key(named name: String) -> NamedKey? {
    if name.count == 1, let character = name.first {
      // The signs on the keys aren't names. Typing them would be worse than saying so.
      return character.isControl || "⌘⌥⌃⇧⇪⎋⏎↩⌤⌅⇥⇤⌫⌦␣".contains(character)
        ? nil : .character(character)
    }
    // X11 names letters by case (`Agrave`, `agrave`), so the exact name comes first.
    if let character = Keysyms.character(named: name) { return .character(character) }
    let plain = name.lowercased().filter { $0 != "_" && $0 != "-" && $0 != " " }
    return table[plain] ?? Keysyms.character(named: name.lowercased()).map { .character($0) }
  }

  /// Every name in the table, for tests.
  package static var all: [String: NamedKey] { table }

  private static let table: [String: NamedKey] = {
    var table: [String: NamedKey] = [:]
    func add(_ names: String, _ key: NamedKey) {
      for name in names.split(separator: " ") { table[String(name)] = key }
    }
    for (names, held) in modifiers { add(names, .modifiers(held)) }
    for (names, code) in keys { add(names, .key(code)) }
    for (names, code, character) in keypad { add(names, .keypad(code, character)) }
    for (names, key) in media { add(names, .media(key)) }
    for (names, character) in characters { add(names, .character(character)) }
    add("isolefttab backtab", .combination([.leftShift], 0x30))
    return table
  }()

  private static let modifiers: [(String, [ModifierKey])] = [
    ("shift shiftl shiftleft leftshift", [.leftShift]),
    ("shiftr shiftright rightshift", [.rightShift]),
    ("ctrl control ctl controll ctrll controlleft leftcontrol", [.leftControl]),
    ("controlr ctrlr controlright rightcontrol", [.rightControl]),
    ("alt option opt altl optionl altleft leftalt leftoption", [.leftOption]),
    (
      "altr optionr altright rightalt rightoption altgr altgraph isolevel3shift modeswitch",
      [.rightOption]
    ),
    (
      "super cmd command meta win windows superl metal cmdl commandl metaleft leftcommand",
      [.leftCommand]
    ),
    ("superr metar cmdr commandr metaright rightcommand", [.rightCommand]),
    ("fn function globe", [.function]),
    ("hyper hyperl hyperr", [.leftControl, .leftOption, .leftShift, .leftCommand]),
  ]

  private static let keys: [(String, UInt16)] = [
    ("return enter isoenter", 0x24),
    ("kpenter numpadenter keypadenter", 0x4C),
    ("tab kptab", 0x30),
    ("escape esc", 0x35),
    ("backspace", 0x33),
    // As on every keyboard but Apple's: the key that deletes forwards.
    ("delete del forwarddelete kpdelete", 0x75),
    ("home kphome", 0x73),
    ("end kpend", 0x77),
    ("pageup prior pgup kppageup kpprior", 0x74),
    ("pagedown next pgdn pgdown kppagedown kpnext", 0x79),
    ("left leftarrow arrowleft kpleft", 0x7B),
    ("right rightarrow arrowright kpright", 0x7C),
    ("down downarrow arrowdown kpdown", 0x7D),
    ("up uparrow arrowup kpup", 0x7E),
    // Where the key sits on a PC keyboard, macOS reads Insert as Help.
    ("help insert ins kpinsert", 0x72),
    ("menu contextmenu apps", 0x6E),
    ("clear numlock kpclear", 0x47),
    ("f1 kpf1", 0x7A), ("f2 kpf2", 0x78), ("f3 kpf3", 0x63), ("f4 kpf4", 0x76), ("f5", 0x60),
    ("f6", 0x61), ("f7", 0x62), ("f8", 0x64), ("f9", 0x65), ("f10", 0x6D), ("f11", 0x67),
    ("f12", 0x6F), ("f13 print printscreen sysreq", 0x69), ("f14 scrolllock", 0x6B),
    ("f15 pause break", 0x71), ("f16", 0x6A), ("f17", 0x40), ("f18", 0x4F), ("f19", 0x50),
    ("f20", 0x5A),
    ("eisutoggle eisu", 0x66),
    ("hiraganakatakana kana kanalock", 0x68),
  ]

  private static let keypad: [(String, UInt16, Character)] = [
    ("kp0 numpad0", 0x52, "0"), ("kp1 numpad1", 0x53, "1"), ("kp2 numpad2", 0x54, "2"),
    ("kp3 numpad3", 0x55, "3"), ("kp4 numpad4", 0x56, "4"), ("kp5 numpad5", 0x57, "5"),
    ("kp6 numpad6", 0x58, "6"), ("kp7 numpad7", 0x59, "7"), ("kp8 numpad8", 0x5B, "8"),
    ("kp9 numpad9", 0x5C, "9"),
    ("kpdecimal numpaddecimal", 0x41, "."),
    ("kpadd numpadadd", 0x45, "+"),
    ("kpsubtract numpadsubtract", 0x4E, "-"),
    ("kpmultiply numpadmultiply", 0x43, "*"),
    ("kpdivide numpaddivide", 0x4B, "/"),
    ("kpequal numpadequal", 0x51, "="),
    ("kpseparator numpadcomma", 0x5F, ","),
  ]

  private static let media: [(String, MediaKey)] = [
    ("xf86audioraisevolume volumeup audiovolumeup", .volumeUp),
    ("xf86audiolowervolume volumedown audiovolumedown", .volumeDown),
    ("xf86audiomute mute volumemute audiovolumemute", .mute),
    ("xf86audioplay xf86audiopause playpause mediaplaypause play", .playPause),
    ("xf86audionext nexttrack mediatracknext medianext", .nextTrack),
    ("xf86audioprev previoustrack prevtrack mediatrackprevious mediaprevious", .previousTrack),
    ("xf86audioforward fastforward mediafastforward", .fastForward),
    ("xf86audiorewind rewind mediarewind", .rewind),
    ("xf86monbrightnessup brightnessup", .brightnessUp),
    ("xf86monbrightnessdown brightnessdown", .brightnessDown),
    ("xf86kbdbrightnessup keyboardbrightnessup", .keyboardLightUp),
    ("xf86kbdbrightnessdown keyboardbrightnessdown", .keyboardLightDown),
    ("xf86kbdlightonoff keyboardbrightnesstoggle", .keyboardLightToggle),
    ("xf86eject eject", .eject),
  ]

  /// Everyday names that X11 doesn't have, or uses for something nobody means.
  private static let characters: [(String, Character)] = [
    ("space spacebar kpspace", " "),
    ("dot fullstop", "."), ("quote singlequote", "'"), ("doublequote", "\""),
    ("backtick backquote", "`"), ("tilde", "~"), ("equals", "="), ("dash hyphen", "-"),
    ("hash pound", "#"), ("caret", "^"), ("pipe", "|"),
    ("leftbracket openbracket", "["), ("rightbracket closebracket", "]"),
    ("leftbrace", "{"), ("rightbrace", "}"), ("leftparen", "("), ("rightparen", ")"),
    ("exclamation exclamationmark", "!"), ("questionmark", "?"), ("euro", "€"),
  ]
}
