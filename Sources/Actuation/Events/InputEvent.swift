import CoreGraphics
import WingsuitCore

extension ModifierKey {
  /// The bit every app reads, plus the one that tells left from right, as real keyboards send them.
  var flags: CGEventFlags {
    switch self {
    case .leftControl: CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x0001)
    case .rightControl: CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x2000)
    case .leftOption: CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x0020)
    case .rightOption: CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x0040)
    case .leftShift: CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x0002)
    case .rightShift: CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x0004)
    case .leftCommand: CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x0008)
    case .rightCommand: CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x0010)
    case .function: .maskSecondaryFn
    }
  }
}

extension KeyModifiers {
  /// The left-hand keys to hold, in the order people press them.
  var keys: [ModifierKey] {
    var keys: [ModifierKey] = []
    if contains(.control) { keys.append(.leftControl) }
    if contains(.option) { keys.append(.leftOption) }
    if contains(.shift) { keys.append(.leftShift) }
    if contains(.command) { keys.append(.leftCommand) }
    if contains(.function) { keys.append(.function) }
    return keys
  }
}

/// A key to press.
struct KeyPress: Sendable, Hashable {
  /// A `kVK_…` virtual key code.
  var code: UInt16
  /// What the key types, when that mustn't depend on the active layout.
  ///
  /// Nil for shortcuts: AppKit's menus ignore a key event that brings its own text, even when it's
  /// the right letter.
  var text: String?

  init(_ code: UInt16, text: String? = nil) {
    self.code = code
    self.text = text
  }

  /// For characters no key makes. Apps read the text and pay no attention to the code.
  static let neutralCode: UInt16 = 0
}

/// One event to post, before it becomes a `CGEvent`.
///
/// Modifier flags aren't part of it. They follow from what's held at the moment of posting, so the
/// flags of an event and the keys that are really down can't disagree.
enum InputEvent: Sendable, Hashable {
  /// A move, or a drag while a button is held.
  case pointer(to: ScreenPoint)
  case buttonDown(MouseButton, at: ScreenPoint, clicks: Int)
  case buttonUp(MouseButton, at: ScreenPoint, clicks: Int)
  /// In points. Positive values show what's further left and further up.
  case scroll(dx: Int, dy: Int, at: ScreenPoint)
  case modifierDown(ModifierKey)
  case modifierUp(ModifierKey)
  case keyDown(KeyPress, isRepeat: Bool)
  case keyUp(KeyPress)
  case mediaDown(MediaKey, isRepeat: Bool)
  case mediaUp(MediaKey)

  /// Where the event puts the pointer.
  var location: ScreenPoint? {
    switch self {
    case .pointer(let point), .buttonDown(_, let point, _), .buttonUp(_, let point, _),
      .scroll(_, _, let point):
      point
    default: nil
    }
  }
}

/// Everything that's pressed right now, so all of it can be let go at any moment.
struct HeldInputs: Sendable, Equatable {
  struct Button: Sendable, Equatable {
    var button: MouseButton
    var pressedAt: ScreenPoint
    var clicks: Int
  }

  private(set) var modifiers: [ModifierKey] = []
  private(set) var keys: [KeyPress] = []
  private(set) var media: [MediaKey] = []
  private(set) var buttons: [Button] = []

  var isEmpty: Bool {
    modifiers.isEmpty && keys.isEmpty && media.isEmpty && buttons.isEmpty
  }

  var flags: CGEventFlags { modifiers.reduce(into: []) { $0.formUnion($1.flags) } }

  mutating func apply(_ event: InputEvent) {
    switch event {
    case .pointer, .scroll: break
    case .buttonDown(let button, let point, let clicks):
      buttons.removeAll { $0.button == button }
      buttons.append(Button(button: button, pressedAt: point, clicks: clicks))
    case .buttonUp(let button, _, _): buttons.removeAll { $0.button == button }
    case .modifierDown(let key): if !modifiers.contains(key) { modifiers.append(key) }
    case .modifierUp(let key): modifiers.removeAll { $0 == key }
    case .keyDown(let key, _): if !keys.contains(key) { keys.append(key) }
    case .keyUp(let key): keys.removeAll { $0 == key }
    case .mediaDown(let key, _): if !media.contains(key) { media.append(key) }
    case .mediaUp(let key): media.removeAll { $0 == key }
    }
  }

  /// Whether a button is down and the pointer has moved since the press.
  func isDragging(at pointer: ScreenPoint?) -> Bool {
    guard let pointer else { return false }
    return buttons.contains { $0.pressedAt.distance(to: pointer) >= 1 }
  }

  /// The events that let everything go. `pointer` is where the agent last put the pointer, `seen`
  /// where it is on screen now.
  ///
  /// A drag that's under way is taken back: released where it began, it moves nothing. Released
  /// where it happens to be, it could drop a file into a stranger's chat. The modifiers go first,
  /// because dropping something on its own place with ⌥ held would make a copy.
  func releases(pointer: ScreenPoint?, seen: ScreenPoint?) -> [InputEvent] {
    let modifierUps = modifiers.reversed().map { InputEvent.modifierUp($0) }
    var events = keys.reversed().map { InputEvent.keyUp($0) }
    events += media.reversed().map { .mediaUp($0) }

    guard isDragging(at: pointer) else {
      events += buttons.reversed().map { .buttonUp($0.button, at: $0.pressedAt, clicks: $0.clicks) }
      return events + modifierUps
    }
    events += modifierUps
    for held in buttons.reversed() {
      events.append(.pointer(to: held.pressedAt))
      events.append(.buttonUp(held.button, at: held.pressedAt, clicks: held.clicks))
    }
    if let seen = seen ?? pointer { events.append(.pointer(to: seen)) }
    return events
  }
}
