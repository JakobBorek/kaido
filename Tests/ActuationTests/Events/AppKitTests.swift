import AppKit
import Synchronization
import Testing
import WingsuitCore

@testable import Actuation

/// Keeps whole events, so they can be handed to AppKit.
private final class CapturingSink: EventSink {
  private let captured = Mutex<[Data]>([])
  let isPermitted = true
  let isSecureInputActive = false
  let pointerLocation: ScreenPoint? = ScreenPoint(x: 900, y: 700)

  // As data, because a `CGEvent` can't cross threads.
  func post(_ event: CGEvent) {
    guard let data = event.data else { return }
    captured.withLock { $0.append(data as Data) }
  }

  func events() -> [NSEvent] {
    captured.withLock { $0 }.compactMap { data in
      CGEvent(withDataAllocator: nil, data: data as CFData).flatMap { NSEvent(cgEvent: $0) }
    }
  }
}

/// What real AppKit makes of the events. They're handed over inside this process: that needs no
/// permission, and nothing reaches the rest of the Mac.
@MainActor @Suite struct AppKitTests {
  private func events(
    for action: InputAction, on keyboard: Keyboard? = nil
  ) async throws -> [NSEvent] {
    let sink = CapturingSink()
    let active = await SystemKeyboard.shared.current()
    let actuator = EventActuator(
      sink: sink, clock: VirtualClock(),
      keyboards: FixedKeyboard(keyboard: keyboard ?? active))
    _ = try await actuator.perform(action, speed: .fast)
    return sink.events()
  }

  // The text input context can stop Swift's main run loop. Keep it in a
  // child, and require all results in addition to a successful exit.
  @Test func aTextViewGetsExactlyTheText() async throws {
    let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
      try await AppKitTests().exerciseTextViews()
    }
    let bytes = Data(try #require(result?.standardOutputContent))
    let actual = try JSONDecoder().decode([[UInt16]].self, from: bytes)
    let expected = Self.textCases.map { Array($0.text.utf16) }
    #expect(actual == expected)
  }

  private static var textCases: [(text: String, layout: String?)] {
    let short = ["US", "Russian"].flatMap { layout in
      TypingTests.samples.map { ($0, Optional(layout)) }
    }
    return short + [(String(repeating: "Zwölf 🥨 jagen שלום quer. ", count: 40), nil)]
  }

  private func exerciseTextViews() async throws {
    _ = NSApplication.shared
    var batches: [[NSEvent]] = []
    for (text, layout) in Self.textCases {
      let keyboard = try layout.map { try Layouts.keyboard($0) }
      batches.append(try await events(for: .type(text), on: keyboard))
    }
    // Deliver synchronously so there is no suspension between keyDown and
    // capturing the UTF-16 contents, even if AppKit stops its run loop.
    var results: [[UInt16]] = []
    for batch in batches {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled,
        backing: .buffered, defer: true)
      window.isReleasedWhenClosed = false
      let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
      view.isAutomaticQuoteSubstitutionEnabled = false
      view.isAutomaticDashSubstitutionEnabled = false
      view.isAutomaticTextReplacementEnabled = false
      window.contentView = view
      window.makeFirstResponder(view)
      for event in batch where event.type == .keyDown { view.keyDown(with: event) }
      results.append(Array(view.string.utf16))
      window.close()
    }
    FileHandle.standardOutput.write(try JSONEncoder().encode(results))
  }

  /// On whichever layout is active on this Mac. The key equivalents are the real test: menus compare
  /// the key the way the system reads it.
  @Test func menusRecognizeTheShortcuts() async throws {
    _ = NSApplication.shared
    let target = MenuTarget()
    let menu = NSMenu()
    let item = NSMenuItem(title: "Test", action: nil, keyEquivalent: "")
    let submenu = NSMenu(title: "Test")
    menu.addItem(item)
    menu.setSubmenu(submenu, for: item)
    let shortcuts: [(String, String, NSEvent.ModifierFlags)] = [
      ("super+s", "s", .command), ("super+shift+z", "z", [.command, .shift]),
      ("super+a", "a", .command), ("super+q", "q", .command), ("super+w", "w", .command),
      ("super+comma", ",", .command), ("super+plus", "+", .command), ("super+1", "1", .command),
      ("super+alt+i", "i", [.command, .option]), ("super+ctrl+f", "f", [.command, .control]),
      ("super+Left", String(UnicodeScalar(NSLeftArrowFunctionKey)!), .command),
      ("super+BackSpace", "\u{8}", .command), ("super+Return", "\r", .command),
    ]
    for (chord, key, modifiers) in shortcuts {
      let entry = NSMenuItem(
        title: chord, action: #selector(MenuTarget.choose), keyEquivalent: key)
      entry.keyEquivalentModifierMask = modifiers
      entry.target = target
      submenu.addItem(entry)
    }
    let layout = await SystemKeyboard.shared.current().active.id
    for (chord, _, _) in shortcuts {
      target.chosen = []
      let events = try await events(for: .key(chord: chord, count: 1))
      let press = try #require(events.first { $0.type == .keyDown })
      #expect(menu.performKeyEquivalent(with: press), "\(chord) on \(layout)")
      #expect(target.chosen == [chord])
    }
  }

  @MainActor private final class MenuTarget: NSObject {
    var chosen: [String] = []
    @objc func choose(_ sender: NSMenuItem) { chosen.append(sender.title) }
  }

  @Test func appKitReadsClicksAndDrags() async throws {
    let point = ScreenPoint(x: 100, y: 100)
    let double = try await events(
      for: .click(.left, count: 2, at: point, modifiers: [.command, .shift]))
    let downs = double.filter { $0.type == .leftMouseDown }
    #expect(downs.map(\.clickCount) == [1, 2])
    // Compared exactly, as many apps do.
    #expect(
      downs.allSatisfy {
        $0.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command, .shift]
      })
    #expect(downs.allSatisfy { $0.pressure == 1 })
    let middle = try await events(for: .click(.middle, count: 1, at: point, modifiers: []))
    #expect(middle.first { $0.type == .otherMouseDown }?.buttonNumber == 2)
    let drag = try await events(
      for: .drag(from: point, to: ScreenPoint(x: 400, y: 100), modifiers: []))
    #expect(drag.filter { $0.type == .leftMouseDragged }.map(\.deltaX).reduce(0, +) == 300)
  }

  @Test(arguments: ["super+s", "ctrl+alt+Delete", "shift+Tab", "F5", "Up"])
  func modifiersCompareExactly(_ chord: String) async throws {
    let press = try #require(
      try await events(for: .key(chord: chord, count: 1)).first { $0.type == .keyDown })
    let flags = press.modifierFlags.intersection(.deviceIndependentFlagsMask)
      .subtracting([.function, .numericPad])
    let held = try KeyChord(chord).held
    var expected: NSEvent.ModifierFlags = []
    if held.contains(.command) { expected.insert(.command) }
    if held.contains(.control) { expected.insert(.control) }
    if held.contains(.option) { expected.insert(.option) }
    if held.contains(.shift) { expected.insert(.shift) }
    #expect(flags == expected)
  }

  /// A real scroll view, with a page three times its size and the middle in view.
  @Test(arguments: ScrollDirection.allCases)
  func aScrollViewShowsWhatLiesInThatDirection(_ direction: ScrollDirection) async throws {
    _ = NSApplication.shared
    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = true
    scrollView.documentView = FlippedView(frame: NSRect(x: 0, y: 0, width: 3000, height: 3000))
    let window = NSWindow(
      contentRect: scrollView.frame, styleMask: .titled, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = scrollView
    let middle = NSPoint(x: 1000, y: 1000)
    scrollView.contentView.scroll(to: middle)
    let events = try await events(
      for: .scroll(direction, amount: 5, at: ScreenPoint(x: 10, y: 10), modifiers: [])
    ).filter { $0.type == .scrollWheel }
    #expect(events.allSatisfy { $0.hasPreciseScrollingDeltas })
    #expect(events.allSatisfy { !$0.isDirectionInvertedFromDevice })
    // Without phases it isn't a swipe, so scrolling sideways never turns into "Back".
    #expect(events.allSatisfy { $0.phase == [] && $0.momentumPhase == [] })
    for event in events { scrollView.scrollWheel(with: event) }
    let moved = scrollView.contentView.bounds.origin
    switch direction {
    case .down: #expect(moved == NSPoint(x: 1000, y: 1300))
    case .up: #expect(moved == NSPoint(x: 1000, y: 700))
    case .right: #expect(moved == NSPoint(x: 1300, y: 1000))
    case .left: #expect(moved == NSPoint(x: 700, y: 1000))
    }
  }

  private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
  }

  @Test func mediaKeysLookLikeTheKeyboards() async throws {
    let events = try await events(for: .key(chord: "XF86AudioNext", count: 1))
    #expect(events.map(\.type) == [.systemDefined, .systemDefined])
    #expect(events.map(\.subtype.rawValue) == [8, 8])
    #expect(events.map(\.data1) == [17 << 16 | 0xA00, 17 << 16 | 0xB00])
    #expect(events.map(\.modifierFlags.rawValue) == [0xA00, 0xB00])
  }

  @Test func specialKeysHaveTheirCharacters() async throws {
    for (chord, characters) in [
      ("Return", "\r"), ("Tab", "\t"), ("Escape", "\u{1B}"), ("BackSpace", "\u{7F}"),
      ("Up", "\u{F700}"), ("Page_Down", "\u{F72D}"), ("Delete", "\u{F728}"), ("F5", "\u{F708}"),
    ] {
      let press = try await events(for: .key(chord: chord, count: 1)).first { $0.type == .keyDown }
      #expect(press?.characters == characters, "\(chord)")
    }
  }
}
