import Testing
import WingsuitCore

@testable import Actuation

/// One combination on one layout, and exactly what has to go out for it.
struct ChordCase: Sendable, CustomTestStringConvertible {
  var layout: String
  var chord: String
  var events: String
  var testDescription: String { "\(chord) on \(layout)" }

  init(_ layout: String, _ chord: String, _ events: String) {
    (self.layout, self.chord, self.events) = (layout, chord, events)
  }
}

@Suite struct ChordTests {
  static let cases: [ChordCase] = [
    ChordCase("US", "Return", "36+ 36-"),
    ChordCase("US", "ctrl+s", "59+ 1+[⌃] 1-[⌃] 59-"),
    ChordCase("US", "super+s", "55+ 1+[⌘] 1-[⌘] 55-"),
    ChordCase("US", "cmd+S", "55+ 1+[⌘] 1-[⌘] 55-"),
    ChordCase("US", "super+shift+4", "55+ 56+ 21+[⇧⌘] 21-[⇧⌘] 56- 55-"),
    ChordCase("US", "s+super", "55+ 1+[⌘] 1-[⌘] 55-"),
    ChordCase("US", "super+plus", "55+ 56+ 24+[⇧⌘] 24-[⇧⌘] 56- 55-"),
    ChordCase("US", "super++", "55+ 56+ 24+[⇧⌘] 24-[⇧⌘] 56- 55-"),
    ChordCase("US", "super+minus", "55+ 27+[⌘] 27-[⌘] 55-"),
    ChordCase("US", "super+question", "55+ 56+ 44+[⇧⌘] 44-[⇧⌘] 56- 55-"),
    ChordCase("US", "alt+Tab", "58+ 48+[⌥] 48-[⌥] 58-"),
    ChordCase("US", "ctrl+alt+Delete", "59+ 58+ 117+[⌃⌥] 117-[⌃⌥] 58- 59-"),
    ChordCase("US", "ctrl+Up", "59+ 126+[⌃] 126-[⌃] 59-"),
    ChordCase("US", "fn+f", "63+ 3+[fn] 3-[fn] 63-"),
    ChordCase("US", "Shift_R+Control_R+a", "60+ 62+ 0+[⌃⇧] 0-[⌃⇧] 62- 60-"),
    ChordCase("US", "ISO_Left_Tab", "56+ 48+[⇧] 48-[⇧] 56-"),
    ChordCase("US", "super", "55+ 55-"),
    ChordCase("US", "a", "0+ 0-"),
    ChordCase("US", "A", "56+ 0+[⇧] 0-[⇧] 56-"),
    ChordCase("US", "shift+a", "56+ 0+[⇧] 0-[⇧] 56-"),
    ChordCase("US", "question", "56+ 44+[⇧] 44-[⇧] 56-"),
    ChordCase("US", "+", "56+ 24+[⇧] 24-[⇧] 56-"),
    ChordCase("US", "space", "49+ 49-"),
    ChordCase("US", " ", "49+ 49-"),
    ChordCase("US", "w+d", "13+ 2+ 2- 13-"),
    ChordCase("US", "KP_5", "87+ 87-"),
    ChordCase("US", "XF86AudioPlay", "media16+ media16-"),

    // Y and Z are swapped, symbols sit on ⇧ and ⌥.
    ChordCase("German", "super+z", "55+ 16+[⌘] 16-[⌘] 55-"),
    ChordCase("German", "super+y", "55+ 6+[⌘] 6-[⌘] 55-"),
    ChordCase("German", "super+plus", "55+ 30+[⌘] 30-[⌘] 55-"),
    ChordCase("German", "super+slash", "55+ 56+ 26+[⇧⌘] 26-[⇧⌘] 56- 55-"),
    ChordCase("German", "at", "58+ 37+[⌥] 37-[⌥] 58-"),
    ChordCase("German", "bracketleft", "58+ 23+[⌥] 23-[⌥] 58-"),
    ChordCase("German", "backslash", "58+ 56+ 26+[⌥⇧] 26-[⌥⇧] 56- 58-"),
    ChordCase("German", "udiaeresis", "33+ 33-"),

    // The digits are on ⇧, and shortcuts with them go without it.
    ChordCase("French", "super+a", "55+ 12+[⌘] 12-[⌘] 55-"),
    ChordCase("French", "super+q", "55+ 0+[⌘] 0-[⌘] 55-"),
    ChordCase("French", "ctrl+a", "59+ 12+[⌃] 12-[⌃] 59-"),
    ChordCase("French", "super+m", "55+ 41+[⌘] 41-[⌘] 55-"),
    ChordCase("French", "super+3", "55+ 20+[⌘] 20-[⌘] 55-"),
    ChordCase("French", "super+shift+3", "55+ 56+ 20+[⇧⌘] 20-[⇧⌘] 56- 55-"),
    ChordCase("French", "3", "56+ 20+[⇧] 20-[⇧] 56-"),
    ChordCase("French", "period", "56+ 43+[⇧] 43-[⇧] 56-"),

    ChordCase("Dvorak", "super+s", "55+ 41+[⌘] 41-[⌘] 55-"),
    ChordCase("Dvorak", "super+v", "55+ 47+[⌘] 47-[⌘] 55-"),
    ChordCase("Dvorak", "ctrl+o", "59+ 1+[⌃] 1-[⌃] 59-"),
    // Turns into QWERTY while ⌘ or ⌃ is held.
    ChordCase("DVORAK-QWERTYCMD", "super+s", "55+ 1+[⌘] 1-[⌘] 55-"),
    ChordCase("DVORAK-QWERTYCMD", "ctrl+c", "59+ 8+[⌃] 8-[⌃] 59-"),
    ChordCase("DVORAK-QWERTYCMD", "s", "41+ 41-"),

    // No Latin letters at all.
    ChordCase("Arabic-NorthAfrica", "super+s", "55+ 1+[⌘] 1-[⌘] 55-"),
    ChordCase("Arabic-NorthAfrica", "super+shift+z", "55+ 56+ 6+[⇧⌘] 6-[⇧⌘] 56- 55-"),
    ChordCase("Arabic-NorthAfrica", "super+comma", "55+ 43+[⌘] 43-[⌘] 55-"),
    ChordCase("Arabic-NorthAfrica", "super+plus", "55+ 56+ 24+[⇧⌘] 24-[⇧⌘] 56- 55-"),
    ChordCase("Arabic-NorthAfrica", "super+minus", "55+ 27+[⌘] 27-[⌘] 55-"),
    ChordCase("Arabic-NorthAfrica", "super+1", "55+ 18+[⌘] 18-[⌘] 55-"),
    ChordCase("Arabic-NorthAfrica", "ctrl+c", "59+ 8+[⌃] 8-[⌃] 59-"),
    ChordCase("Arabic-NorthAfrica", "alt+f", "58+ 3+[⌥] 3-[⌥] 58-"),
    ChordCase("Russian", "super+ы", "55+ 1+[⌘] 1-[⌘] 55-"),
    ChordCase("Arabic-NorthAfrica", "Return", "36+ 36-"),
    ChordCase("Arabic-NorthAfrica", "super+Tab", "55+ 48+[⌘] 48-[⌘] 55-"),
    ChordCase("Arabic", "ctrl+1", "59+ 18+[⌃] 18-[⌃] 59-"),
    ChordCase("Russian", "super+c", "55+ 8+[⌘] 8-[⌘] 55-"),
    ChordCase("Greek", "super+v", "55+ 9+[⌘] 9-[⌘] 55-"),
    ChordCase("Hebrew", "super+w", "55+ 13+[⌘] 13-[⌘] 55-"),

    ChordCase("Portuguese", "super+plus", "55+ 24+[⌘] 24-[⌘] 55-"),
    ChordCase("Portuguese", "super+minus", "55+ 44+[⌘] 44-[⌘] 55-"),
    ChordCase("Portuguese", "ccedilla", "41+ 41-"),
    // The accents are dead keys, which is no obstacle in a shortcut.
    ChordCase("Portuguese", "super+grave", "55+ 56+ 30+[⇧⌘] 30-[⇧⌘] 56- 55-"),
  ]

  @Test(arguments: cases) func postsExactly(_ test: ChordCase) async throws {
    let rig = Rig(try await Layouts.keyboard(test.layout))
    #expect(try await rig.log(.key(chord: test.chord, count: 1)) == test.events)
  }

  /// The user's own case: an Arabic layout with U.S. or Portuguese behind it.
  @Test(
    arguments: [
      "Arabic", "Arabic-NorthAfrica", "ArabicPC", "Arabic-QWERTY", "Arabic-AZERTY", "Hebrew",
      "Russian", "Greek", "Persian", "Thai", "Bulgarian",
    ], ["US", "Portuguese"])
  func shortcutsWorkOnLayoutsWithoutLatinLetters(_ name: String, _ latin: String) async throws {
    let keyboard = try await Layouts.keyboard(name, latin: latin)
    let us = try await Layouts.named("US")
    for letter in "abcdefghijklmnopqrstuvwxyz" {
      for held: KeyModifiers in [.command, [.command, .shift], .control, [.command, .option]] {
        let stroke = try #require(keyboard.stroke(forShortcut: letter, holding: held))
        #expect(stroke == us.stroke(typing: letter), "\(letter) with \(held.symbols)")
      }
      // What the app will read with ⌘ held is the letter itself.
      let code = try #require(keyboard.stroke(forShortcut: letter, holding: .command)).code
      #expect(keyboard.active.output(of: code, with: .command) == String(letter))
    }
  }

  @Test(arguments: ["US", "German", "French", "Dvorak", "Portuguese", "ABC-AZERTY", "Spanish"])
  func everyLetterAndDigitOfALatinLayoutTypesItself(_ name: String) async throws {
    let keyboard = try await Layouts.keyboard(name)
    for character in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,-+?!()/ " {
      let press = keyboard.press(character, holdingShift: false)
      #expect(press.key.text == nil, "\(character) has a key")
      #expect(keyboard.active.output(of: press.key.code, with: press.needs) == String(character))
    }
  }

  @Test func shortcutsNeverCarryText() async throws {
    // AppKit's menus ignore a key event that brings its own text.
    let rig = Rig(try await Layouts.keyboard("Arabic-NorthAfrica"))
    let planner = ActionPlanner(
      pacing: Pacing(.fast), keyRepeat: KeyRepeat(delay: 0.4, interval: 0.03),
      variation: Variation(seed: 1), keyboard: try await Layouts.keyboard("Arabic-NorthAfrica"),
      held: HeldInputs())
    for chord in ["super+s", "ctrl+c", "alt+f", "super+KP_1", "super+shift+plus", "F5", "Return"] {
      for step in try planner.plan(.key(chord: chord, count: 1)).steps {
        if case .post(.keyDown(let key, _)) = step.act { #expect(key.text == nil, "\(chord)") }
      }
    }
    // A bare letter does, because the Arabic layout would type another one.
    let letter = try await rig.run(.key(chord: "a", count: 1))
    #expect(letter.map(\.text) == ["a", "a"])
    #expect(letter.map(\.keyCode) == [0, 0])
    let capital = try await rig.run(.key(chord: "shift+a", count: 1))
    #expect(capital.filter { $0.type == .keyDown }.map(\.text) == ["A"])
  }

  @Test func aCharacterWithoutAKeyIsTypedButCannotBeAShortcut() async throws {
    let rig = Rig(try await Layouts.keyboard("US"))
    let events = try await rig.run(.key(chord: "U1F600", count: 1))
    #expect(events.map(\.text) == ["😀", "😀"])
    await #expect(throws: ActuationError.unknownKey("😀")) {
      try await rig.run(.key(chord: "super+😀", count: 1))
    }
  }

  @Test func aRepeatPressesTheWholeCombinationAgain() async throws {
    let events = try await Rig().run(.key(chord: "super+Tab", count: 3))
    #expect(
      events.map(\.description)
        == Array(repeating: ["55+", "48+[⌘]", "48-[⌘]", "55-"], count: 3).flatMap(\.self))
    #expect(try await Rig().run(.key(chord: "Down", count: 100)).count == 200)
    await #expect(throws: ActuationError.self) {
      try await Rig().run(.key(chord: "Down", count: 0))
    }
  }

  @Test func aHeldKeyRepeatsLikeOnRealHardware() async throws {
    let rig = Rig()
    let events = try await rig.run(.holdKey(chord: "Down", duration: .seconds(1)))
    #expect(events.first?.description == "125+")
    #expect(events.last?.description == "125-")
    let repeats = events.dropFirst().dropLast()
    #expect(repeats.allSatisfy { $0.description == "125+r" })
    // 400 ms, then one every 30 ms.
    #expect(repeats.count == 20)
    #expect(events[1].at - events[0].at == .milliseconds(400))
    #expect(events[2].at - events[1].at == .milliseconds(30))
    #expect(events[events.count - 1].at - events[0].at == .seconds(1))
  }

  @Test func heldModifiersDoNotRepeat() async throws {
    let events = try await Rig().run(.holdKey(chord: "shift", duration: .seconds(2)))
    #expect(events.map(\.description) == ["56+", "56-"])
    #expect(events[1].at - events[0].at == .seconds(2))
    let none = try await Rig().run(.holdKey(chord: "a", duration: .zero))
    #expect(none.map(\.description) == ["0+", "0-"])
  }

  @Test func heldMediaKeysRepeat() async throws {
    let events = try await Rig().run(
      .holdKey(chord: "XF86AudioLowerVolume", duration: .milliseconds(450)))
    #expect(events.map(\.description) == ["media1+", "media1+r", "media1+r", "media1-"])
  }

  @Test func keyRepeatSettingsAreKeptWithinReason() {
    let off = KeyRepeat(delay: 0.5, interval: 5000)
    #expect(off.interval == .milliseconds(120))
    #expect(KeyRepeat(delay: 0, interval: 0).interval == .milliseconds(15))
  }
}
