import AppKit
import Synchronization
import WingsuitCore

/// Sends events to a practice window in this process only. No global input or pasteboard.
@MainActor
public final class FixtureActuator: Actuating {
  private weak var fixture: FixtureController?
  private nonisolated let generation = Mutex(0)
  private nonisolated let cursor = Mutex<ScreenPoint?>(nil)
  private var running = false
  private var held: ScreenPoint?

  public init(_ fixture: FixtureController) { self.fixture = fixture }
  public nonisolated var cursorLocation: ScreenPoint? { cursor.withLock { $0 } }
  public nonisolated func interrupt() {
    generation.withLock { $0 &+= 1 }
    Task { @MainActor [weak self] in self?.held = nil }
  }

  /// A sheet covers the window it belongs to, so it gets the input.
  private var target: NSWindow? { fixture?.window.map { $0.attachedSheet ?? $0 } }

  private func check(_ ticket: Int, _ window: NSWindow) throws {
    guard !Task.isCancelled, generation.withLock({ $0 }) == ticket else {
      throw ActuationError.interrupted
    }
    guard window === target, window.isVisible
    else { throw ActuationError.failed("The practice window is no longer available.") }
  }

  public func perform(_ action: InputAction, speed: ActionSpeed) async throws -> ActuationReceipt {
    guard let window = target, !running else {
      throw ActuationError.failed("The practice window is closed or busy.")
    }
    running = true
    defer { running = false }
    let ticket = generation.withLock { $0 }
    try check(ticket, window)
    let first = MonotonicTime.now()
    switch action {
    case .move(let to):
      _ = try location(to, window)
      cursor.withLock { $0 = to }
    case .click(let button, let count, let point, let modifiers):
      guard let point = point ?? cursorLocation, 1...3 ~= count else { throw missingTarget }
      for number in 1...count {
        try check(ticket, window)
        try await mouse(window, button, at: point, to: point, count: number, modifiers: modifiers)
      }
    case .drag(let from, let to, let modifiers):
      try await mouse(window, .left, at: from, to: to, count: 1, modifiers: modifiers)
    case .mouseDown:
      guard let point = cursorLocation else { throw missingTarget }
      // Post a complete pair on release. AppKit's tracking loop otherwise blocks the main actor.
      held = point
    case .mouseUp:
      guard let start = held, let end = cursorLocation else { throw missingTarget }
      held = nil
      try await mouse(window, .left, at: start, to: end, count: 1, modifiers: [])
    case .type(let text):
      for character in text {
        try check(ticket, window)
        try key(window, code: 0, characters: String(character), flags: [])
        try await Task.sleep(for: speed.typingInterval)
      }
    case .key(let name, let count):
      guard count > 0 else { throw ActuationError.unknownKey(name) }
      for _ in 0..<count {
        try check(ticket, window)
        try chord(name, window)
        await Task.yield()
      }
    case .holdKey(let name, let duration):
      let parsed = try KeyChord(name)
      let (code, characters) = try stroke(parsed, name)
      let flags = flags(parsed.held)
      try sendKey(window, code, characters, flags, down: true)
      defer { try? sendKey(window, code, characters, flags, down: false) }
      let end = ContinuousClock.now + duration
      while ContinuousClock.now < end {
        try check(ticket, window)
        try await Task.sleep(for: .milliseconds(5))
      }
    case .scroll(let direction, let amount, let point, let modifiers):
      guard let point = point ?? cursorLocation else { throw missingTarget }
      let local = try location(point, window)
      let delta = Int32(clamping: min(max(0, amount), 1000))
      let y: Int32 = direction == .up ? delta : direction == .down ? -delta : 0
      let x: Int32 = direction == .left ? delta : direction == .right ? -delta : 0
      guard
        let cg = CGEvent(
          scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
          wheel1: y, wheel2: x, wheel3: 0)
      else { throw missingTarget }
      cg.location = point.cgPoint
      cg.flags = CGEventFlags(rawValue: UInt64(flags(modifiers).rawValue))
      cg.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag)
      guard let event = NSEvent(cgEvent: cg), let view = window.contentView else {
        throw missingTarget
      }
      view.hitTest(view.convert(local, from: nil))?.scrollWheel(with: event)
      cursor.withLock { $0 = point }
    }
    return ActuationReceipt(firstEventAt: first, lastEventAt: .now())
  }

  private var missingTarget: ActuationError { .failed("No matching practice control.") }

  private func location(_ point: ScreenPoint, _ window: NSWindow) throws -> NSPoint {
    guard let height = NSScreen.screens.first?.frame.height, let content = window.contentView else {
      throw missingTarget
    }
    let local = window.convertPoint(fromScreen: CGPoint(x: point.x, y: height - point.y))
    guard content.bounds.contains(content.convert(local, from: nil)) else { throw missingTarget }
    return local
  }

  private func mouse(
    _ window: NSWindow, _ button: MouseButton, at start: ScreenPoint,
    to end: ScreenPoint, count: Int, modifiers: KeyModifiers
  ) async throws {
    let source = try location(start, window)
    let destination = try location(end, window)
    let types: (down: NSEvent.EventType, drag: NSEvent.EventType, up: NSEvent.EventType)
    switch button {
    case .left: types = (.leftMouseDown, .leftMouseDragged, .leftMouseUp)
    case .right: types = (.rightMouseDown, .rightMouseDragged, .rightMouseUp)
    case .middle: types = (.otherMouseDown, .otherMouseDragged, .otherMouseUp)
    }
    let number = Self.nextNumber
    Self.nextNumber = number == 32_767 ? 1 : number + 1
    func make(_ type: NSEvent.EventType, _ location: NSPoint) throws -> NSEvent {
      guard
        let event = NSEvent.mouseEvent(
          with: type, location: location, modifierFlags: flags(modifiers),
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: number, clickCount: count, pressure: type == types.up ? 0 : 1)
      else { throw missingTarget }
      event.cgEvent?.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag)
      return event
    }
    let down = try make(types.down, source)
    let drag = start == end ? nil : try make(types.drag, destination)
    let up = try make(types.up, destination)
    // Both halves must pass through the same AppKit queue. Sending the down
    // directly leaves NSApp.currentEvent pointing at a previous input. A native
    // editor can also consume the up in a nested tracking loop, so wait for a
    // private marker *after* the pair instead of trying to observe the up.
    guard
      let marker = NSEvent.otherEvent(
        with: .applicationDefined, location: .zero, modifierFlags: [],
        timestamp: up.timestamp, windowNumber: window.windowNumber,
        context: nil, subtype: 0, data1: Int(SyntheticEvent.tag), data2: number)
    else { throw missingTarget }
    let delivery = Delivery()
    guard
      let monitor = NSEvent.addLocalMonitorForEvents(
        matching: .applicationDefined,
        handler: {
          event in
          // AppKit copies posted events, so compare the payload and not object identity.
          guard event.data1 == Int(SyntheticEvent.tag), event.data2 == number else { return event }
          delivery.finished = true
          return nil
        })
    else { throw missingTarget }
    defer { NSEvent.removeMonitor(monitor) }
    // Insert at the head in reverse order without suspending between events.
    NSApp.postEvent(marker, atStart: true)
    NSApp.postEvent(up, atStart: true)
    if let drag { NSApp.postEvent(drag, atStart: true) }
    NSApp.postEvent(down, atStart: true)
    let deadline = ContinuousClock.now + .seconds(2)
    while !delivery.finished {
      guard ContinuousClock.now < deadline else {
        throw ActuationError.failed("AppKit did not finish the practice click.")
      }
      try await Task.sleep(for: .milliseconds(2))
    }
    try Task.checkCancellation()
    cursor.withLock { $0 = end }
  }

  private static var nextNumber = 1
  @MainActor private final class Delivery { var finished = false }

  private func flags(_ modifiers: KeyModifiers) -> NSEvent.ModifierFlags {
    var flags: NSEvent.ModifierFlags = []
    if modifiers.contains(.command) { flags.insert(.command) }
    if modifiers.contains(.option) { flags.insert(.option) }
    if modifiers.contains(.shift) { flags.insert(.shift) }
    if modifiers.contains(.control) { flags.insert(.control) }
    return flags
  }

  private func stroke(_ parsed: KeyChord, _ name: String) throws -> (UInt16, String) {
    guard parsed.keys.count == 1, let value = parsed.keys.first else {
      throw ActuationError.unknownKey(name)
    }
    switch value {
    case .key(let code):
      return (code, [36: "\r", 48: "\t", 51: "\u{7f}", 53: "\u{1b}", 76: "\r"][code] ?? "")
    case .keypad(let code, let c): return (code, String(c))
    case .character(let c):
      let codes: [Character: UInt16] = ["a": 0, "c": 8, "v": 9, "x": 7, "z": 6, "f": 3, " ": 49]
      return (codes[c] ?? 0, parsed.held.contains(.shift) ? String(c).uppercased() : String(c))
    default: throw ActuationError.unknownKey(name)
    }
  }

  private func chord(_ name: String, _ window: NSWindow) throws {
    let parsed = try KeyChord(name)
    let (code, characters) = try stroke(parsed, name)
    try key(window, code: code, characters: characters, flags: flags(parsed.held))
  }

  private func key(
    _ window: NSWindow, code: UInt16, characters: String, flags: NSEvent.ModifierFlags
  ) throws {
    try sendKey(window, code, characters, flags, down: true)
    try sendKey(window, code, characters, flags, down: false)
  }

  private func sendKey(
    _ window: NSWindow, _ code: UInt16, _ characters: String,
    _ flags: NSEvent.ModifierFlags, down: Bool
  ) throws {
    if fixture?.state.focused == "password"
      || (window.firstResponder as? NSTextView)?.delegate is NSSecureTextField
    {
      throw ActuationError.secureInputActive
    }
    guard !flags.contains(.command) || characters.lowercased() == "a" else {
      throw ActuationError.failed("External shortcuts are unavailable in practice.")
    }
    guard
      let event = NSEvent.keyEvent(
        with: down ? .keyDown : .keyUp, location: .zero,
        modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
    else { throw missingTarget }
    event.cgEvent?.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag)
    window.sendEvent(event)
  }
}
