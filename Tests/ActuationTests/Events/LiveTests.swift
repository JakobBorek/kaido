import AppKit
import Testing
import WingsuitCore

@testable import Actuation

/// Tier B: real events through the whole system, posted only onto a window of this test. Before each
/// one the test makes sure that this window is what's under the pointer or has the keyboard.
@MainActor
@Suite(
  .serialized, .tags(.live),
  .enabled(
    if: ProcessInfo.processInfo.environment["WINGSUIT_LIVE_TESTS"] == "1",
    "live tests need WINGSUIT_LIVE_TESTS=1"),
  .enabled(
    if: AXIsProcessTrusted(),
    "NOT RUN: this process has no Accessibility permission, so it can't post real events"))
struct LiveTests {
  /// A small panel that can take the keyboard without bringing this process to the front.
  @MainActor private final class Stage {
    final class Panel: NSPanel {
      override var canBecomeKey: Bool { true }
    }

    let panel: Panel
    let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 260, height: 160))
    let list = NSScrollView(frame: NSRect(x: 280, y: 0, width: 100, height: 160))

    init() throws {
      NSApplication.shared.setActivationPolicy(.accessory)
      let screen = try #require(NSScreen.main)
      panel = Panel(
        contentRect: NSRect(
          x: screen.visibleFrame.midX - 190, y: screen.visibleFrame.midY - 80, width: 380,
          height: 160),
        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
      panel.isReleasedWhenClosed = false
      panel.title = "Wingsuit live test"
      panel.level = .floating
      let content = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 160))
      text.isAutomaticQuoteSubstitutionEnabled = false
      list.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 4000))
      content.addSubview(text)
      content.addSubview(list)
      panel.contentView = content
      panel.makeKeyAndOrderFront(nil)
    }

    /// The middle of a view on the desktop. Throws unless the panel is what's visible there.
    func middle(of view: NSView) throws -> ScreenPoint {
      let mainHeight = try #require(NSScreen.screens.first).frame.height
      let frame = panel.convertToScreen(view.convert(view.bounds, to: nil))
      let point = ScreenPoint(x: frame.midX, y: mainHeight - frame.midY)
      let windows =
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
      let top = windows.first { window in
        guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds),
          (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01
        else { return false }
        return rect.contains(point.cgPoint)
      }
      let owner = try #require(top?[kCGWindowOwnerPID as String] as? Int32)
      try #require(owner == getpid(), "another window covers the test's own")
      return point
    }

    func wait(_ what: Comment, until condition: () -> Bool) async throws {
      for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
      try #require(condition(), what)
    }
  }

  @Test func realEventsReachTheWindow() async throws {
    let stage = try Stage()
    defer { stage.panel.close() }
    try await stage.wait("the panel opens") { stage.panel.isVisible && stage.panel.isKeyWindow }
    let actuator = EventActuator()
    let before = try #require(SystemEventSink().pointerLocation)

    _ = try await actuator.perform(
      .click(.left, count: 1, at: try stage.middle(of: stage.text), modifiers: []), speed: .balanced
    )
    let after = try #require(SystemEventSink().pointerLocation)
    #expect(after.distance(to: before) < 2, "the pointer is back")
    try await stage.wait("the text has the keyboard") {
      stage.panel.isKeyWindow && stage.panel.firstResponder === stage.text
    }

    let sample = "Hello, Wörld! 👩🏽‍🚀 שלום\nsecond line"
    _ = try await actuator.perform(.type(sample), speed: .balanced)
    try await stage.wait("the text arrives") { stage.text.string.utf16.count >= sample.utf16.count }
    #expect(stage.text.string == sample)

    try #require(stage.panel.isKeyWindow)
    let long = String(repeating: "Zwölf Boxkämpfer jagen Viktor. ", count: 40)
    _ = try await actuator.perform(.type("\n" + long), speed: .fast)
    try await stage.wait("the long text arrives") { stage.text.string.hasSuffix(long) }

    let list = try stage.middle(of: stage.list)
    let origin = stage.list.contentView.bounds.origin.y
    _ = try await actuator.perform(
      .scroll(.up, amount: 5, at: list, modifiers: []), speed: .balanced)
    // The document isn't flipped, so further up means a larger y.
    try await stage.wait("the list scrolls") {
      abs(stage.list.contentView.bounds.origin.y - origin - 300) < 1
    }
    #expect(
      CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: [.maskCommand, .maskShift]))
    #expect(!CGEventSource.buttonState(.combinedSessionState, button: .left))
  }
}
