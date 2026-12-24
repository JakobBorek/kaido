/// A modifier key where it sits on the keyboard. The raw value is its virtual key code.
package enum ModifierKey: UInt16, Sendable, Hashable, CaseIterable {
  case leftControl = 0x3B
  case rightControl = 0x3E
  case leftOption = 0x3A
  case rightOption = 0x3D
  case leftShift = 0x38
  case rightShift = 0x3C
  case leftCommand = 0x37
  case rightCommand = 0x36
  case function = 0x3F

  package var modifier: KeyModifiers {
    switch self {
    case .leftControl, .rightControl: .control
    case .leftOption, .rightOption: .option
    case .leftShift, .rightShift: .shift
    case .leftCommand, .rightCommand: .command
    case .function: .function
    }
  }

}

extension KeyModifiers {
  /// With one of these held, a key is a shortcut and types nothing.
  package static let shortcut: KeyModifiers = [.command, .control, .function]
}

/// The keys macOS handles itself instead of sending them to an app. The raw value is the system's
/// `NX_KEYTYPE_…` number.
package enum MediaKey: Int, Sendable, Hashable, CaseIterable {
  case volumeUp = 0
  case volumeDown = 1
  case brightnessUp = 2
  case brightnessDown = 3
  case mute = 7
  case eject = 14
  case playPause = 16
  case nextTrack = 17
  case previousTrack = 18
  case fastForward = 19
  case rewind = 20
  case keyboardLightUp = 21
  case keyboardLightDown = 22
  case keyboardLightToggle = 23
}

extension Character {
  /// Whether it's an order to an app rather than text.
  package var isControl: Bool {
    unicodeScalars.contains { $0.properties.generalCategory == .control }
  }
}
