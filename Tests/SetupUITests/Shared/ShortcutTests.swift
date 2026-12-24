import AppKit
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct ShortcutTests {
  private let store = InMemorySettingsStore()
  private let hotkeys = NamingHotkeys()

  private func model() -> ShortcutModel {
    ShortcutModel(settings: SettingsMirror(store), hotkeys: hotkeys)
  }

  @Test func recordsACombination() {
    let model = model()
    model.startRecording()
    #expect(hotkeys.registered[.toggleBar] == nil)
    model.hold([.control, .option])
    #expect(model.held == [.control, .option])
    // fn comes along with some keys whether or not it's held.
    model.press(keyCode: 40, modifiers: [.control, .option, .function])
    #expect(!model.isRecording)
    let expected = KeyCombo(keyCode: 40, modifiers: [.control, .option])
    #expect(store.current.shortcut == expected)
    #expect(hotkeys.registered[.toggleBar] == expected)
    #expect(model.name == "⌃⌥K")
  }

  @Test func escapeKeepsTheOldShortcutWorking() {
    let model = model()
    model.startRecording()
    model.press(keyCode: 53, modifiers: [])
    #expect(!model.isRecording)
    #expect(store.current.shortcut == .optionUp)
    #expect(hotkeys.registered[.toggleBar] == .optionUp)
  }

  @Test func detectsTheInputSourceShortcutAndOffersAnother() {
    hotkeys.system = [.controlSpace: "Select the previous input source"]
    store.update { $0.shortcut = .controlSpace }
    let model = model()
    #expect(model.systemConflict == "Select the previous input source")
    #expect(model.suggestion == .optionUp)
    #expect(model.use(.controlSpace) == false)
    #expect(model.problem?.message.contains("Select the previous input source") == true)
    #expect(model.use(.optionUp))
    #expect(model.problem == nil)
    #expect(model.systemConflict == nil)
    #expect(store.current.shortcut == .optionUp)
  }

  @Test func staysOpenAfterACollisionSoAnotherCanBePressed() {
    hotkeys.otherApps = [KeyCombo(keyCode: 40, modifiers: .option)]
    let model = model()
    model.startRecording()
    model.press(keyCode: 40, modifiers: .option)
    #expect(model.isRecording)
    #expect(model.problem?.message == "Another app already uses ⌥K.")
    model.press(keyCode: 38, modifiers: .option)
    #expect(!model.isRecording)
    #expect(model.problem == nil)
  }

  @Test func cancellingWithATakenShortcutLeavesTheFallback() {
    hotkeys.system = [.optionUp: "Something else"]
    let model = model()
    model.startRecording()
    model.cancelRecording()
    #expect(hotkeys.registered[.toggleBar] == .controlOptionUp)
  }

  @Test func offersNothingThatIsTakenToo() {
    hotkeys.system = [.optionUp: "A", .controlOptionUp: "B"]
    #expect(model().suggestion == .controlSpace)
  }

  @Test(arguments: [
    (KeyCombo(keyCode: 0, modifiers: []), false),
    (KeyCombo(keyCode: 0, modifiers: .shift), false),
    (KeyCombo(keyCode: 8, modifiers: .command), false),  // ⌘C
    (KeyCombo(keyCode: 2, modifiers: .command), false),  // ⌘D, Wingsuit's own
    (KeyCombo(keyCode: 53, modifiers: [.shift, .command]), false),  // the emergency stop
    (KeyCombo(keyCode: 53, modifiers: .control), false),
    (KeyCombo(keyCode: 122, modifiers: []), true),  // F1
    (KeyCombo(keyCode: 8, modifiers: [.command, .option]), true),
    (KeyCombo(keyCode: 49, modifiers: .option), true),
    (.optionUp, true), (.controlOptionUp, true),
  ])
  func refusesWhatWouldBreakTyping(_ combo: KeyCombo, _ isFine: Bool) {
    #expect(model().use(combo) == isFine)
  }

  /// The user's keyboard is Russian. The keys arrive as key codes, and Russian letters come with them.
  @Test func recordsOnAnRussianLayout() throws {
    let model = model()
    model.startRecording()
    let event = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [.control, .option], timestamp: 0,
        windowNumber: 0, context: nil, characters: "т", charactersIgnoringModifiers: "т",
        isARepeat: false, keyCode: 40))
    #expect(KeyListener.handle(event, model))
    #expect(store.current.shortcut == KeyCombo(keyCode: 40, modifiers: [.control, .option]))
    #expect(model.name == "⌃⌥K")
    #expect(!KeyListener.handle(event, model), "Keys belong to the window again after recording")
  }

  @Test func readsShortcutsAloud() {
    #expect(SpokenKeys.name("⌃⌥Space") == "Control Option Space")
    #expect(SpokenKeys.name("⇧⌘↩") == "Shift Command Return")
  }
}

@MainActor
@Suite struct WindowCommandTests {
  private func event(_ keyCode: UInt16, _ typed: String, _ flags: NSEvent.ModifierFlags) throws
    -> NSEvent
  {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
        context: nil, characters: typed, charactersIgnoringModifiers: typed, isARepeat: false,
        keyCode: keyCode))
  }

  @Test func pasteWorksOnAnRussianKeyboard() throws {
    let layout = LatinLayout.named("com.apple.keylayout.US")
    #expect(WindowCommand(try event(9, "м", .command), layout: layout) == .paste)
    #expect(WindowCommand(try event(13, "ц", .command), layout: layout) == .close)
    #expect(WindowCommand(try event(6, "я", [.command, .shift]), layout: layout) == .redo)
    #expect(WindowCommand(try event(9, "м", []), layout: layout) == nil)
    #expect(WindowCommand(try event(9, "м", [.command, .option]), layout: layout) == nil)
  }

  @Test func pasteReachesTheFieldWithoutAMenuBar() throws {
    #expect(WindowCommand.paste.editingAction == #selector(NSText.paste(_:)))
    #expect(WindowCommand.close.editingAction == nil)
  }
}
