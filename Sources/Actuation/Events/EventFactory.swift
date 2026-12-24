import AppKit
import CoreGraphics
import WingsuitCore

/// Makes the `CGEvent` for an `InputEvent`, tagged as Wingsuit's own.
struct EventFactory {
  /// A state of our own: whatever the user is holding down doesn't leak into the agent's events, and
  /// the state ID tells them from the hardware's (§2.14).
  private let source: CGEventSource?

  init() {
    source = CGEventSource(stateID: .privateState)
    source?.userData = SyntheticEvent.tag
    // By default the user's own mouse and keyboard are ignored for a quarter of a second after each
    // posted event, and during a drag. Nobody could take over from an agent that's typing.
    source?.localEventsSuppressionInterval = 0
    let everything: CGEventFilterMask = [
      .permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents,
    ]
    for state in [
      CGEventSuppressionState.eventSuppressionStateSuppressionInterval,
      .eventSuppressionStateRemoteMouseDrag,
    ] {
      source?.setLocalEventsFilterDuringSuppressionState(everything, state: state)
    }
  }

  /// `held` is what's down once the event has happened, `pointer` where the pointer was before.
  func event(
    for input: InputEvent, holding held: HeldInputs, pointer: ScreenPoint?, keyboardType: UInt32?
  ) throws(ActuationError) -> CGEvent {
    var flags = held.flags
    var event: CGEvent?
    switch input {
    case .pointer(let point):
      let button = held.buttons.last?.button
      event = mouse(button.map(\.draggedType) ?? .mouseMoved, button ?? .left, at: point)
    case .buttonDown(let button, let point, let clicks):
      event = mouse(button.downType, button, at: point)
      event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
    case .buttonUp(let button, let point, let clicks):
      event = mouse(button.upType, button, at: point)
      event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
    case .scroll(let dx, let dy, let point):
      // Synthetic events skip the "natural scrolling" switch, which only turns the hardware's
      // around. Positive always means towards the top or the left.
      event = CGEvent(
        scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
        wheel1: Int32(clamping: dy), wheel2: Int32(clamping: dx), wheel3: 0)
      event?.location = point.cgPoint
    case .modifierDown(let key), .modifierUp(let key):
      var isDown = false
      if case .modifierDown = input { isDown = true }
      event = CGEvent(keyboardEventSource: source, virtualKey: key.rawValue, keyDown: isDown)
    case .keyDown(let key, let isRepeat):
      event = self.key(key, isDown: true, keyboardType)
      if isRepeat { event?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
      flags.formUnion(Self.flags(ofKey: key.code))
    case .keyUp(let key):
      event = self.key(key, isDown: false, keyboardType)
      flags.formUnion(Self.flags(ofKey: key.code))
    case .mediaDown(let key, let isRepeat):
      event = media(key, isDown: true, isRepeat: isRepeat, at: pointer)
      flags = event?.flags ?? flags
    case .mediaUp(let key):
      event = media(key, isDown: false, isRepeat: false, at: pointer)
      flags = event?.flags ?? flags
    }
    guard let event else { throw .failed("macOS couldn't create the event") }

    // Set outright. Left alone, CoreGraphics adds bit 29 to keyboard events, and apps that compare
    // the modifiers exactly then don't recognize the shortcut.
    event.flags = flags
    if let point = input.location, let pointer, input.movesPointer {
      // Sliders and 3D views follow these instead of the location.
      event.setIntegerValueField(
        .mouseEventDeltaX, value: Int64(point.x.rounded()) - Int64(pointer.x.rounded()))
      event.setIntegerValueField(
        .mouseEventDeltaY, value: Int64(point.y.rounded()) - Int64(pointer.y.rounded()))
    }
    event.setIntegerValueField(.eventSourceUserData, value: SyntheticEvent.tag)
    return event
  }

  private func mouse(_ type: CGEventType, _ button: MouseButton, at point: ScreenPoint) -> CGEvent?
  {
    CGEvent(
      mouseEventSource: source, mouseType: type, mouseCursorPosition: point.cgPoint,
      mouseButton: button.cgButton)
  }

  private func key(_ key: KeyPress, isDown: Bool, _ keyboardType: UInt32?) -> CGEvent? {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: isDown)
    else { return nil }
    if let keyboardType {
      // The app must read the key code with the table it was looked up in.
      event.setIntegerValueField(.keyboardEventKeyboardType, value: Int64(keyboardType))
    }
    if let text = key.text {
      let units = Array(text.utf16)
      event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
    }
    return event
  }

  /// Media keys travel as system-defined events, which only `NSEvent` can make.
  private func media(
    _ key: MediaKey, isDown: Bool, isRepeat: Bool, at pointer: ScreenPoint?
  ) -> CGEvent? {
    let state = isDown ? 0xA : 0xB
    let made = NSEvent.otherEvent(
      with: .systemDefined, location: .zero,
      modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state) << 8), timestamp: 0,
      windowNumber: 0, context: nil, subtype: Self.mediaSubtype,
      data1: key.rawValue << 16 | state << 8 | (isRepeat ? 1 : 0), data2: -1)
    guard let event = made?.cgEvent else { return nil }
    event.setSource(source)
    if let pointer { event.location = pointer.cgPoint }
    return event
  }

  /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS`
  static let mediaSubtype: Int16 = 8

  /// The flags a key has by itself. Mission Control's ⌃↑, for one, isn't recognized without them.
  static func flags(ofKey code: UInt16) -> CGEventFlags {
    switch code {
    case 0x7B...0x7E: [.maskNumericPad, .maskSecondaryFn]
    case 0x72: [.maskHelp, .maskSecondaryFn]
    // F1 to F19, Home, End, Page Up, Page Down, forward delete and the keypad's Clear.
    case 0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, 0x69, 0x6B, 0x71,
      0x6A, 0x40, 0x4F, 0x50, 0x73, 0x77, 0x74, 0x79, 0x75, 0x47:
      .maskSecondaryFn
    // The keypad.
    case 0x41, 0x43, 0x45, 0x4B, 0x4C, 0x4E, 0x51...0x59, 0x5B, 0x5C: .maskNumericPad
    default: []
    }
  }
}

extension InputEvent {
  fileprivate var movesPointer: Bool {
    if case .pointer = self { return true }
    return false
  }
}

extension MouseButton {
  fileprivate var cgButton: CGMouseButton {
    switch self {
    case .left: .left
    case .right: .right
    case .middle: .center
    }
  }

  fileprivate var downType: CGEventType {
    switch self {
    case .left: .leftMouseDown
    case .right: .rightMouseDown
    case .middle: .otherMouseDown
    }
  }

  fileprivate var upType: CGEventType {
    switch self {
    case .left: .leftMouseUp
    case .right: .rightMouseUp
    case .middle: .otherMouseUp
    }
  }

  fileprivate var draggedType: CGEventType {
    switch self {
    case .left: .leftMouseDragged
    case .right: .rightMouseDragged
    case .middle: .otherMouseDragged
    }
  }
}
