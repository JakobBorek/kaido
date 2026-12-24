import AppKit
import CoreGraphics
import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Actuation

/// An event as it went out, read back from the finished `CGEvent`.
struct Posted: Sendable, Equatable, CustomStringConvertible {
  var type: CGEventType
  var at: MonotonicTime
  var location: ScreenPoint
  var flags: CGEventFlags
  var keyCode: UInt16
  /// The text the event carries. For shortcuts it's what the system fills in, so tests of those
  /// look at `description` instead.
  var text: String
  var clicks: Int
  var button: Int64
  var isRepeat: Bool
  var dx: Int64
  var dy: Int64
  var tag: Int64
  var sourceState: Int64
  /// The data of a media key event.
  var media: Int

  init(_ event: CGEvent, at time: MonotonicTime) {
    type = event.type
    at = time
    location = ScreenPoint(event.location)
    flags = event.flags
    keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    clicks = Int(event.getIntegerValueField(.mouseEventClickState))
    button = event.getIntegerValueField(.mouseEventButtonNumber)
    isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    let isScroll = event.type == .scrollWheel
    dx = event.getIntegerValueField(
      isScroll ? .scrollWheelEventPointDeltaAxis2 : .mouseEventDeltaX)
    dy = event.getIntegerValueField(
      isScroll ? .scrollWheelEventPointDeltaAxis1 : .mouseEventDeltaY)
    tag = event.getIntegerValueField(.eventSourceUserData)
    sourceState = event.getIntegerValueField(.eventSourceStateID)
    var units = [UniChar](repeating: 0, count: 256)
    var length = 0
    if event.type == .keyDown || event.type == .keyUp {
      event.keyboardGetUnicodeString(
        maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
    }
    text = String(decoding: units.prefix(length), as: UTF16.self)
    media = event.type.rawValue == 14 ? NSEvent(cgEvent: event)?.data1 ?? 0 : 0
  }

  var isMedia: Bool { type.rawValue == 14 }

  /// Short enough to compare whole sequences: `⌘↓ s↓ s↑ ⌘↑` reads `55+ 1+[⌘] 1-[⌘] 55-`.
  var description: String {
    let held = modifiers.symbols + (modifiers.contains(.function) ? "fn" : "")
    let suffix = held.isEmpty ? "" : "[\(held)]"
    let place = "@\(Int(location.x.rounded())),\(Int(location.y.rounded()))"
    switch type {
    case .mouseMoved: return "move\(place)\(suffix)"
    case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: return "drag\(place)\(suffix)"
    case .leftMouseDown: return "left+\(clicks)\(place)\(suffix)"
    case .leftMouseUp: return "left-\(clicks)\(place)\(suffix)"
    case .rightMouseDown: return "right+\(clicks)\(place)\(suffix)"
    case .rightMouseUp: return "right-\(clicks)\(place)\(suffix)"
    case .otherMouseDown: return "middle+\(clicks)\(place)\(suffix)"
    case .otherMouseUp: return "middle-\(clicks)\(place)\(suffix)"
    case .scrollWheel: return "scroll(\(dx),\(dy))\(place)\(suffix)"
    case .keyDown: return "\(keyCode)+\(isRepeat ? "r" : "")\(suffix)"
    case .keyUp: return "\(keyCode)-\(suffix)"
    case .flagsChanged:
      let isDown = ModifierKey(rawValue: keyCode).map { flags.isSuperset(of: $0.flags) } ?? false
      return "\(keyCode)\(isDown ? "+" : "-")"
    default:
      return
        "media\(media >> 16)\((media >> 8) & 0xFF == 0xA ? "+" : "-")\(media & 1 == 1 ? "r" : "")"
    }
  }

  /// The modifiers that are held, without the bits that arrows and function keys always have.
  var modifiers: KeyModifiers {
    var result: KeyModifiers = []
    if flags.contains(.maskShift) { result.insert(.shift) }
    if flags.contains(.maskControl) { result.insert(.control) }
    if flags.contains(.maskAlternate) { result.insert(.option) }
    if flags.contains(.maskCommand) { result.insert(.command) }
    if flags.subtracting(EventFactory.flags(ofKey: keyCode)).contains(.maskSecondaryFn) {
      result.insert(.function)
    }
    return result
  }
}

/// Keeps events instead of posting them, and moves an imaginary pointer as the system would.
final class RecordingSink: EventSink {
  private struct State {
    var events: [Posted] = []
    var pointer: ScreenPoint?
    var isPermitted = true
    var isSecure = false
    /// Turns secure input on after this many events.
    var securesAfter: Int?
  }
  private let state: Mutex<State>
  private let clock: any ActuationClock

  init(clock: any ActuationClock, pointer: ScreenPoint? = ScreenPoint(x: 900, y: 700)) {
    self.clock = clock
    state = Mutex(State(pointer: pointer))
  }

  var isPermitted: Bool {
    get { state.withLock { $0.isPermitted } }
    set { state.withLock { $0.isPermitted = newValue } }
  }
  var isSecureInputActive: Bool {
    get {
      state.withLock {
        $0.isSecure || $0.securesAfter.map { [n = $0.events.count] in n >= $0 } ?? false
      }
    }
    set { state.withLock { $0.isSecure = newValue } }
  }
  var pointerLocation: ScreenPoint? {
    get { state.withLock { $0.pointer } }
    set { state.withLock { $0.pointer = newValue } }
  }
  func secureInput(afterEvents count: Int?) { state.withLock { $0.securesAfter = count } }

  func post(_ event: CGEvent) {
    let posted = Posted(event, at: clock.now())
    state.withLock { state in
      state.events.append(posted)
      if posted.type.isMouse { state.pointer = posted.location }
    }
  }

  var events: [Posted] { state.withLock { $0.events } }
  var count: Int { state.withLock { $0.events.count } }
  var log: String { events.map(\.description).joined(separator: " ") }
  func clear() { state.withLock { $0.events = [] } }
}

extension CGEventType {
  var isMouse: Bool {
    switch self {
    case .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown,
      .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged:
      true
    default: false
    }
  }
}

/// Jumps to each deadline instead of waiting for it, so a minute of typing takes no time and every
/// event has an exact timestamp.
final class VirtualClock: ActuationClock {
  private struct State {
    var now = MonotonicTime(nanoseconds: 1_000_000_000)
    var waits = 0
    var onWait: (@Sendable (Int) -> Void)?
  }
  private let state = Mutex(State())

  func now() -> MonotonicTime { state.withLock { $0.now } }

  func wait(until deadline: MonotonicTime, alarm: Alarm) {
    let (count, action) = state.withLock { state in
      state.waits += 1
      state.now = max(state.now, deadline)
      return (state.waits, state.onWait)
    }
    action?(count)
  }

  /// Called during every wait, with the number of waits so far.
  func onWait(_ action: (@Sendable (Int) -> Void)?) {
    state.withLock {
      $0.onWait = action
      $0.waits = 0
    }
  }

  func advance(by duration: Duration) { state.withLock { $0.now = $0.now + duration } }
}

struct FixedKeyboard: KeyboardProviding {
  var keyboard: Keyboard
  func current() async -> Keyboard { keyboard }
}

enum Layouts {
  /// The keyboard types macOS uses for third-party ANSI and ISO keyboards.
  static let ansi: UInt32 = 40
  static let iso: UInt32 = 41

  /// One of the layouts macOS comes with. Nothing on the Mac is switched.
  @MainActor
  static func named(_ name: String, type: UInt32 = ansi) throws -> KeyboardLayout {
    try #require(
      SystemKeyboard.installedLayout(id: "com.apple.keylayout.\(name)", keyboardType: type),
      "macOS has no layout called \(name)")
  }

  @MainActor
  static func keyboard(_ name: String, latin: String = "US") throws -> Keyboard {
    Keyboard(active: try named(name), latin: try named(latin))
  }
}

/// An actuator on a recording sink and a virtual clock.
struct Rig: Sendable {
  let clock = VirtualClock()
  let sink: RecordingSink
  let actuator: EventActuator

  init(_ keyboard: Keyboard = Keyboard(active: .us), pointer: ScreenPoint? = home) {
    sink = RecordingSink(clock: clock, pointer: pointer)
    actuator = EventActuator(
      sink: sink, clock: clock, keyboards: FixedKeyboard(keyboard: keyboard), seed: 7)
  }

  /// Where the user left the pointer.
  static let home = ScreenPoint(x: 900, y: 700)

  /// Performs the action and returns what it posted.
  @discardableResult
  func run(_ action: InputAction, _ speed: ActionSpeed = .fast) async throws -> [Posted] {
    let before = sink.count
    _ = try await actuator.perform(action, speed: speed)
    return Array(sink.events.dropFirst(before))
  }

  func log(_ action: InputAction, _ speed: ActionSpeed = .fast) async throws -> String {
    try await run(action, speed).map(\.description).joined(separator: " ")
  }
}

/// What's still down after a sequence of events, worked out from the events alone.
func stillPressed(after events: [Posted]) -> [String] {
  var down: Set<String> = []
  func set(_ name: String, _ isDown: Bool) {
    if isDown { down.insert(name) } else { down.remove(name) }
  }
  for event in events {
    switch event.type {
    case .leftMouseDown, .leftMouseUp: set("left", event.type == .leftMouseDown)
    case .rightMouseDown, .rightMouseUp: set("right", event.type == .rightMouseDown)
    case .otherMouseDown, .otherMouseUp: set("middle", event.type == .otherMouseDown)
    case .keyDown, .keyUp: set("key \(event.keyCode)", event.type == .keyDown)
    case .flagsChanged: set("modifier \(event.keyCode)", event.description.hasSuffix("+"))
    default:
      if event.isMedia { set("media \(event.media >> 16)", event.description.hasSuffix("+")) }
    }
  }
  if let last = events.last, !last.isMedia, !last.modifiers.isEmpty { down.insert("flags") }
  return down.sorted()
}

extension Tag {
  @Tag static var live: Self
}
