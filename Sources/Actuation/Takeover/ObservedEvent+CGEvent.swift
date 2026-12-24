import AppKit
import CoreGraphics
import WingsuitCore

extension ObservedEvent {
  static let watchedTypes: [CGEventType] = [
    .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
    .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel, .keyDown,
    .keyUp, .flagsChanged,
  ]

  /// Nil for events that say nothing about the user.
  init?(_ type: CGEventType, _ event: CGEvent, previousModifiers: KeyModifiers) {
    let modifiers = KeyModifiers(event.flags)
    guard let kind = Self.kind(type, event, modifiers: modifiers, previous: previousModifiers)
    else { return nil }
    self.init(
      kind: kind, modifiers: modifiers, isOurs: Self.isOurs(event), at: MonotonicTime(of: event))
  }

  /// Our events carry the tag. The process ID catches one whose tag got lost on the way. Events from
  /// other automation or remote control count as the user's: a takeover must always win.
  private static func isOurs(_ event: CGEvent) -> Bool {
    SyntheticEvent.isSynthetic(event)
      || event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
  }

  private static func kind(
    _ type: CGEventType, _ event: CGEvent, modifiers: KeyModifiers, previous: KeyModifiers
  ) -> Kind? {
    let clicks = Int(event.getIntegerValueField(.mouseEventClickState))
    let isMiddle = event.getIntegerValueField(.mouseEventButtonNumber) == 2
    switch type {
    case .mouseMoved:
      let dx = Double(event.getIntegerValueField(.mouseEventDeltaX))
      let dy = Double(event.getIntegerValueField(.mouseEventDeltaY))
      return .moved(distance: (dx * dx + dy * dy).squareRoot())
    case .leftMouseDown: return .mouseDown(.left, clicks: clicks)
    case .leftMouseUp: return .mouseUp(.left)
    case .leftMouseDragged: return .dragged(.left)
    case .rightMouseDown: return .mouseDown(.right, clicks: clicks)
    case .rightMouseUp: return .mouseUp(.right)
    case .rightMouseDragged: return .dragged(.right)
    // Side buttons act like a middle button here: what matters is that the user pressed something.
    case .otherMouseDown: return .mouseDown(.middle, clicks: isMiddle ? clicks : 1)
    case .otherMouseUp: return .mouseUp(.middle)
    case .otherMouseDragged: return .dragged(.middle)
    case .scrollWheel:
      return .scrolled(
        dx: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2),
        dy: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1),
        isMomentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0)
    case .keyDown, .keyUp:
      let keyCode = UInt16(clamping: event.getIntegerValueField(.keyboardEventKeycode))
      guard type == .keyDown else { return .keyUp(keyCode: keyCode) }
      return .keyDown(
        keyCode: keyCode, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
    case .flagsChanged:
      return .modifiersChanged(isPress: !modifiers.subtracting(previous).isEmpty)
    default: return nil
    }
  }
}

extension KeyModifiers {
  init(_ flags: CGEventFlags) {
    self = []
    if flags.contains(.maskShift) { insert(.shift) }
    if flags.contains(.maskControl) { insert(.control) }
    if flags.contains(.maskAlternate) { insert(.option) }
    if flags.contains(.maskCommand) { insert(.command) }
    if flags.contains(.maskSecondaryFn) { insert(.function) }
  }
}

extension MonotonicTime {
  /// Event timestamps are documented as nanoseconds, but on Apple silicon some sources deliver raw
  /// ticks. The right reading is the one closest to now that isn't in the future.
  init(of event: CGEvent) {
    let now = MonotonicTime.now()
    let raw = UInt64(event.timestamp)
    guard raw > 0 else {
      self = now
      return
    }
    let slack = now + .milliseconds(1)
    let readings = [MonotonicTime(nanoseconds: raw), MonotonicTime(machTicks: raw)]
    self = readings.filter { $0 <= slack }.max() ?? now
  }
}

extension UserInput {
  /// `characters` stay nil during secure input, such as while typing a password.
  init(_ observed: ObservedEvent, event: CGEvent, isSecureInput: Bool) {
    let kind: Kind
    switch observed.kind {
    case .moved: kind = .mouseMoved
    case .dragged(let button): kind = .mouseDragged(button)
    case .mouseDown(let button, let clicks): kind = .mouseDown(button, clicks: clicks)
    case .mouseUp(let button): kind = .mouseUp(button)
    case .scrolled(let dx, let dy, _): kind = .scrolled(dx: dx, dy: dy)
    case .keyDown(let keyCode, let isRepeat):
      kind = .keyDown(
        keyCode: keyCode, characters: isSecureInput ? nil : event.typedCharacters,
        isRepeat: isRepeat)
    case .keyUp(let keyCode): kind = .keyUp(keyCode: keyCode)
    case .modifiersChanged: kind = .modifiersChanged
    }
    self.init(
      kind: kind, location: ScreenPoint(x: event.location.x, y: event.location.y),
      modifiers: observed.modifiers, at: observed.at)
  }
}

extension CGEvent {
  fileprivate var typedCharacters: String? {
    var length = 0
    var buffer = [UniChar](repeating: 0, count: 8)
    keyboardGetUnicodeString(
      maxStringLength: buffer.count, actualStringLength: &length, unicodeString: &buffer)
    return length > 0 ? String(utf16CodeUnits: buffer, count: min(length, buffer.count)) : nil
  }
}
