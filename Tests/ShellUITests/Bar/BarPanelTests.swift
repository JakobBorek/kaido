import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
import WingsuitCore

@testable import ShellUI

/// The real panel with its real views, never put on screen. Keys go to it directly, so nothing
/// reaches the user's apps and the user keeps the keyboard.
@MainActor
struct BarPanelTests {
  private final class Log {
    var submitted: [String] = []
    var calls: [String] = []
    var corners: [BarCorner] = []
    var spots: [BarSpot?] = []
  }

  private let log = Log()
  private let state = ShellState()
  private let controller: BarPanelController
  private var panel: BarPanel { controller.panel }

  init() throws {
    _ = NSApplication.shared
    var actions = ShellActions()
    let log = log
    actions.submit = { log.submitted.append($0) }
    actions.toggleVoice = { log.calls.append("voice") }
    actions.openSettings = { log.calls.append("settings") }
    actions.resume = { log.calls.append("resume") }
    actions.stop = { log.calls.append("stop") }
    actions.pause = { log.calls.append("pause") }
    actions.moved = {
      log.corners.append($0)
      log.spots.append($1)
    }
    controller = BarPanelController(state: state, actions: actions)
    let screen = BarScreen(
      id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 949), topInset: 32)
    controller.screens = { [screen] }
    controller.activeScreen = { screen }
    controller.preferences = { DisplayPreferences(reduceMotion: true) }
    controller.mount()
  }

  private func press(
    _ code: Int, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [],
    isRepeat: Bool = false
  ) {
    let event = key(
      code, characters, modifiers, isRepeat: isRepeat, window: panel.windowNumber)
    if modifiers.contains(.command), panel.performKeyEquivalent(with: event) { return }
    panel.sendEvent(event)
  }

  private func type(_ text: String) {
    for character in text { press(kVK_ANSI_A, String(character)) }
  }

  // MARK: Window

  @Test func thePanelNeverTakesFocusByItself() {
    #expect(panel.styleMask.contains(.nonactivatingPanel) && !panel.canBecomeKey)
    #expect(!panel.canBecomeMain && panel.becomesKeyOnlyIfNeeded && !panel.hidesOnDeactivate)
    #expect(panel.level == .statusBar && !panel.hasShadow && !panel.isOpaque)
    #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
    #expect(panel.contentView?.needsPanelToBecomeKey == false, "a click on a button keeps focus")
    #expect(panel.contentView?.acceptsFirstMouse(for: nil) == true)
    controller.model.beginTyping()
    #expect(panel.takesKeyboard)
    controller.model.endTyping()
    #expect(!panel.takesKeyboard && !panel.canBecomeKey)
  }

  // MARK: Typing

  @Test func typedTextIsSentWithReturn() throws {
    controller.model.beginTyping()
    let field = try #require(panel.draftView)
    #expect(field.isEditing)
    type("open Safari")
    #expect(state.draft == "open Safari")
    press(kVK_Return, "\r")
    #expect(log.submitted == ["open Safari"])
    #expect(state.draft.isEmpty && !field.isEditing)
  }

  @Test func shiftAndOptionReturnStartANewLine() {
    controller.model.beginTyping()
    type("one")
    press(kVK_Return, "\r", .shift)
    type("two")
    press(kVK_Return, "\r", .option)
    type("three")
    #expect(state.draft == "one\ntwo\nthree" && log.submitted.isEmpty)
  }

  @Test func aHeldReturnSendsOnce() {
    controller.model.beginTyping()
    type("go")
    press(kVK_Return, "\r", isRepeat: true)
    #expect(log.submitted.isEmpty, "still held from before")
    press(kVK_Return, "\r")
    #expect(log.submitted == ["go"])
  }

  @Test func returnContinuesAPausedTask() {
    state.tasks = [TaskSnapshot(title: "A", request: "A", state: .paused(.userPaused))]
    controller.model.beginTyping()
    press(kVK_Return, "\r")
    #expect(log.calls == ["resume"] && log.submitted.isEmpty)
  }

  @Test func escapeLeavesTheFieldAndKeepsTheDraft() throws {
    controller.model.beginTyping()
    type("half")
    press(kVK_Escape, "\u{1B}")
    #expect(!controller.model.isTyping && state.draft == "half")
    #expect(try #require(panel.draftView).string == "half")
    controller.model.beginTyping()
    type("way")
    #expect(state.draft == "halfway", "the caret is back at the end")
  }

  @Test func returnFinishesACompositionInsteadOfSending() throws {
    controller.model.beginTyping()
    let field = try #require(panel.draftView)
    field.setMarkedText(
      "にほん", selectedRange: NSRange(location: 3, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(controller.model.fieldContent == .draft, "no placeholder behind the composition")
    #expect(field.hasMarkedText())
    // SwiftUI may update the view in the middle of it.
    field.replaceText(with: state.draft)
    #expect(field.hasMarkedText())
    field.insertText("日本", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(state.draft == "日本" && log.submitted.isEmpty)
  }

  @Test func arabicTextRunsFromTheRight() throws {
    controller.model.beginTyping()
    type("פתח Safari")
    let field = try #require(panel.draftView)
    let layout = try #require(field.layoutManager)
    let container = try #require(field.textContainer)
    layout.ensureLayout(for: container)
    let first = layout.boundingRect(
      forGlyphRange: layout.glyphRange(
        forCharacterRange: NSRange(location: 0, length: 1), actualCharacterRange: nil),
      in: container)
    #expect(first.maxX > field.bounds.width - 2, "the first letter is at the right edge")
    field.replaceText(with: "Open Safari")
    layout.ensureLayout(for: container)
    #expect(layout.usedRect(for: container).minX < 1)
  }

  // MARK: Shortcuts

  /// With a Russian layout the event carries "в" for the D key.
  @Test func commandDWorksWithARussianLayout() {
    controller.model.beginTyping()
    press(kVK_ANSI_D, "в", .command)
    press(kVK_ANSI_Comma, "б", .command)
    #expect(log.calls == ["voice", "settings"])
    #expect(state.draft.isEmpty, "a shortcut types nothing")
  }

  @Test func editingShortcutsWorkWithoutAnEditMenu() throws {
    controller.model.beginTyping()
    type("wing")
    let field = try #require(panel.draftView)
    press(kVK_ANSI_A, "ф", .command)
    #expect(field.selectedRange() == NSRange(location: 0, length: 4))
    type("s")
    #expect(state.draft == "s")
    press(kVK_ANSI_Z, "я", .command)
    #expect(state.draft == "wing")
    press(kVK_ANSI_Z, "я", [.command, .shift])
    #expect(state.draft == "s")
  }

  @Test func undoCannotBringBackWhatWasSent() {
    controller.model.beginTyping()
    type("secret plan")
    press(kVK_Return, "\r")
    controller.model.beginTyping()
    controller.mount()
    press(kVK_ANSI_Z, "z", .command)
    #expect(state.draft.isEmpty)
  }

  // MARK: Tab

  @Test func tabReachesTheButtonsAndSpacePressesThem() {
    state.tasks = [TaskSnapshot(title: "A", request: "A", state: .acting)]
    controller.model.beginTyping()
    press(kVK_Tab, "\t")
    #expect(controller.model.focusedControl == .microphone)
    #expect(panel.draftView?.isEditing == false)
    press(kVK_Space, " ")
    press(kVK_Tab, "\t")
    press(kVK_Return, "\r")
    #expect(log.calls == ["voice", "pause"])
    press(kVK_Tab, "\u{19}", .shift)
    press(kVK_Tab, "\u{19}", .shift)
    #expect(controller.model.isTyping)
    type("x")
    #expect(state.draft == "x")
  }

  // MARK: The agent's own events

  @Test func theAgentCannotTypeIntoTheBar() throws {
    controller.model.beginTyping()
    let source = CGEventSource(stateID: .privateState)
    let event = try #require(
      CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_X), keyDown: true))
    event.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag)
    let own = try #require(NSEvent(cgEvent: event))
    #expect(BarPanel.isWingsuitsOwn(own))
    panel.sendEvent(own)
    #expect(state.draft.isEmpty)
    // AppKit may reuse the NSEvent already created for a CGEvent.
    let other = try #require(
      CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_X), keyDown: true))
    let untagged = try #require(NSEvent(cgEvent: other))
    #expect(!BarPanel.isWingsuitsOwn(untagged))
  }

  // MARK: Growth

  @Test func theFieldGrowsToFourLines() throws {
    let field = try #require(panel.draftView)
    let line = BarMetrics().lineHeight
    func height(_ text: String) -> CGFloat {
      field.replaceText(with: text)
      return field.textHeight(width: 360, limit: 4 * line)
    }
    #expect(height("") == line && height("one") == line)
    #expect(height("one\ntwo") == 2 * line)
    #expect(height("one\n") == 2 * line, "the caret is already on the next line")
    #expect(height("a\nb\nc\nd") == 4 * line)
    #expect(height("a\nb\nc\nd\ne\nf") >= 5 * line)
    #expect(height("פתח את ספארי") == line, "Hebrew is no taller than Latin")
  }

  @Test func aPastedBookDoesNotFreezeTheBar() throws {
    let field = try #require(panel.draftView)
    let book = String(repeating: "All work and no play makes a long book. ", count: 25_000)
    let start = MonotonicTime.now()
    field.replaceText(with: book)
    _ = field.textHeight(width: 360, limit: 84)
    #expect(MonotonicTime.now().milliseconds(since: start) < 3000)
  }

  // MARK: Position

  @Test func theBarStaysWhereItIsDroppedAndRemembersIt() throws {
    let screen = try #require(controller.activeScreen())
    // The icon is let go in the lower right.
    panel.setFrameOrigin(CGPoint(x: 900, y: -700))
    let icon = BarPlacement.icon(in: panel.frame, side: .topCenter, opensUp: false, on: screen)
    controller.drop(at: icon)
    let spot = try #require(state.spot)
    #expect(log.spots == [spot] && state.opensUp)
    let now = BarPlacement.icon(
      in: panel.frame, side: state.side, opensUp: state.opensUp, on: screen)
    #expect(abs(now.x - icon.x) <= 1 && abs(now.y - icon.y) <= 1, "exactly there")
    controller.drop(at: icon)
    #expect(log.spots.count <= 2)
  }

  @Test func droppingItNearACornerPutsItThere() {
    let home = controller.home(.topRight).origin
    controller.corner = .topRight
    panel.setFrameOrigin(CGPoint(x: home.x - 12, y: home.y - 9))
    controller.drop(at: CGPoint(x: 1400, y: 900))
    #expect(state.corner == .topRight && state.spot == nil && log.corners.isEmpty)
    #expect(panel.frame.origin == home)
  }

  @Test func settingTheCornerIsNotAUserChange() {
    controller.corner = .topLeft
    #expect(state.corner == .topLeft && log.corners.isEmpty)
    #expect(panel.frame.origin == controller.home(.topLeft).origin)
  }

  @Test func theBarFollowsItsDisplay() {
    let second = BarScreen(
      id: 2, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
      visibleFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1056), topInset: 24)
    controller.screens = { [second] }
    controller.activeScreen = { second }
    // The first display was unplugged.
    controller.screensChanged()
    #expect(panel.frame == BarPlacement.panelFrame(for: .topCenter, on: second))
  }
}
