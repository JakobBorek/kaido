import CoreGraphics
import Foundation

/// Marks the events Wingsuit posts, so its own clicks are never mistaken for the user's.
public enum SyntheticEvent {
  /// Stored in `CGEventField.eventSourceUserData` of every event Wingsuit posts ("WING").
  public static let tag: Int64 = 0x5749_4E47

  public static func isSynthetic(_ event: CGEvent) -> Bool {
    event.getIntegerValueField(.eventSourceUserData) == tag
  }
}

/// Settings → Action speed (§2.13). Independent of `ModelSpeed`.
public enum ActionSpeed: String, Sendable, Hashable, Codable, CaseIterable {
  case deliberate, balanced, fast

  /// How long the agent's cursor glides to its target.
  public var glide: Duration {
    switch self {
    case .deliberate: .milliseconds(450)
    case .balanced: .milliseconds(220)
    case .fast: .milliseconds(90)
    }
  }

  /// Rest after each action. On top of this, the watcher decides when the screen is ready.
  public var pauseAfterAction: Duration {
    switch self {
    case .deliberate: .milliseconds(250)
    case .balanced: .milliseconds(60)
    case .fast: .zero
    }
  }

  /// Average gap between typed characters.
  public var typingInterval: Duration {
    switch self {
    case .deliberate: .milliseconds(45)
    case .balanced: .milliseconds(12)
    case .fast: .milliseconds(2)
    }
  }
}

public enum ActuationError: Error, Sendable, Equatable {
  /// Accessibility permission is missing, so events can't be posted.
  case notPermitted
  case unknownKey(String)
  /// A takeover or stop interrupted the action. Held keys and buttons were released.
  case interrupted
  /// Secure input is on. Wingsuit doesn't type into password fields.
  case secureInputActive
  case failed(String)
}

/// When an action's events went out.
public struct ActuationReceipt: Sendable, Hashable {
  public var firstEventAt: MonotonicTime
  public var lastEventAt: MonotonicTime

  public init(firstEventAt: MonotonicTime, lastEventAt: MonotonicTime) {
    self.firstEventAt = firstEventAt
    self.lastEventAt = lastEventAt
  }
}

/// Posts mouse and keyboard events. Implemented in `Actuation` with `CGEvent`, and in `FixtureKit`
/// with events injected into the fixture's own process, which needs no permission.
///
/// Implementations tag every event with `SyntheticEvent.tag`, put the user's pointer back after a
/// click (§2.12), and check for interruption between any two events, so a takeover stops even a
/// long `type` within one character.
public protocol Actuating: Sendable {
  /// Performs one action at the given speed. The caller animates the agent's cursor separately.
  /// Throws `ActuationError.interrupted` when `interrupt()` is called meanwhile.
  func perform(_ action: InputAction, speed: ActionSpeed) async throws -> ActuationReceipt

  /// Stops the running action and releases every held key and button. Callable from any thread,
  /// returns without waiting. Later actions work normally.
  func interrupt()

  /// Where the agent's cursor is: the target of its last pointer action.
  var cursorLocation: ScreenPoint? { get }
}

/// A physical input by the user. Never one of Wingsuit's own events.
public struct UserInput: Sendable, Hashable {
  public enum Kind: Sendable, Hashable {
    case mouseMoved
    case mouseDown(MouseButton, clicks: Int)
    case mouseUp(MouseButton)
    case mouseDragged(MouseButton)
    case scrolled(dx: Double, dy: Double)
    /// `characters` is nil whenever secure input is on.
    case keyDown(keyCode: UInt16, characters: String?, isRepeat: Bool)
    case keyUp(keyCode: UInt16)
    case modifiersChanged
  }

  public var kind: Kind
  public var location: ScreenPoint
  public var modifiers: KeyModifiers
  /// The event's own timestamp, not when it was handled.
  public var at: MonotonicTime
  /// Meant for the app itself: a click on the bar, typing in its field, its shortcut.
  public var isForApp = false

  public init(
    kind: Kind, location: ScreenPoint, modifiers: KeyModifiers = [], at: MonotonicTime = .now()
  ) {
    self.kind = kind
    self.location = location
    self.modifiers = modifiers
    self.at = at
  }
}

public enum StopSignal: Sendable, Hashable {
  /// Esc pressed twice within a second (§2.15).
  case escapeTwice
  /// ⇧⌘Esc. Always registered, works even without Accessibility permission.
  case hardKill
}

/// Notices when the user takes over (§2.14). Implemented in `Actuation` with a `CGEventTap`.
public protocol TakeoverMonitoring: Sendable {
  /// Starts the tap. Throws `ActuationError.notPermitted` without Accessibility permission; the
  /// hard-kill shortcut works regardless.
  func start() async throws
  func stop() async

  /// Calls `handler` on the tap's own thread for the first physical input after a quiet spell. This
  /// is the ≤16 ms path: call `Actuating.interrupt()` directly from it and nothing slower.
  /// Movements under 3 points are ignored, because a bumped desk isn't a takeover.
  func onTakeover(_ handler: @escaping @Sendable (UserInput) -> Void)

  /// Every physical input, for demonstrations and idle detection. Costs nothing with no listeners.
  func inputs() -> AsyncStream<UserInput>

  func stopSignals() -> AsyncStream<StopSignal>

  /// Time since the last physical input.
  /// Since the last click, key, drag or turn of the wheel. Moving the pointer doesn't count.
  var idleTime: Duration { get }

  /// While true, Esc belongs to Wingsuit's text field, so `escapeTwice` isn't sent.
  func setTextFieldHasDraft(_ hasDraft: Bool)
}

/// A key with modifiers, e.g. ⌥↑.
public struct KeyCombo: Sendable, Hashable, Codable {
  /// A `kVK_…` virtual key code.
  public var keyCode: UInt16
  public var modifiers: KeyModifiers

  public init(keyCode: UInt16, modifiers: KeyModifiers) {
    self.keyCode = keyCode
    self.modifiers = modifiers
  }

  /// Opens Wingsuit, unless the user chose something else.
  public static let optionUp = KeyCombo(keyCode: 126, modifiers: .option)
  /// Takes its place while another app has it.
  public static let controlOptionUp = KeyCombo(keyCode: 126, modifiers: [.control, .option])
  public static let controlSpace = KeyCombo(keyCode: 49, modifiers: .control)
  public static let optionSpace = KeyCombo(keyCode: 49, modifiers: .option)
  /// Mutes and unmutes the microphone from any app.
  public static let optionM = KeyCombo(keyCode: 46, modifiers: .option)
  /// Starts and ends dictation into the app in front.
  public static let optionD = KeyCombo(keyCode: 2, modifiers: .option)
  public static let shiftCommandEscape = KeyCombo(keyCode: 53, modifiers: [.shift, .command])
}

public enum HotkeyError: Error, Sendable, Equatable {
  /// The system or another app already owns it. Carries a readable name of the owner when known.
  case taken(by: String?)
  case invalid
}

public enum HotkeyAction: String, Sendable, Hashable, CaseIterable {
  case toggleBar, hardKill, toggleVoice, toggleMute, toggleDictation
}

/// Global shortcuts. Implemented in `Actuation` with Carbon hot keys, which need no permission.
@MainActor
public protocol HotkeyRegistering: AnyObject, Sendable {
  /// Replaces the action's earlier shortcut. Throws `.taken` on a collision and keeps the old one.
  func register(_ combo: KeyCombo, for action: HotkeyAction) throws
  func unregister(_ action: HotkeyAction)

  /// Called on the main thread, with the time of the key press for measuring latency.
  var onPress: ((HotkeyAction, MonotonicTime) -> Void)? { get set }

  /// The system shortcut that uses this combination, e.g. `Select the previous input source`.
  func systemConflict(for combo: KeyCombo) -> String?

  /// How the combination looks on the user's keyboard layout, e.g. `⌥↑`.
  func displayName(for combo: KeyCombo) -> String
}
