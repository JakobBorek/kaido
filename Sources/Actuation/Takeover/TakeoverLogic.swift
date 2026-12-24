import WingsuitCore

/// One event as the tap saw it, reduced to what the decisions need.
struct ObservedEvent: Sendable, Equatable {
  enum Kind: Sendable, Equatable {
    /// `distance` is how far the pointer travelled with this event, in points.
    case moved(distance: Double)
    case dragged(MouseButton)
    case mouseDown(MouseButton, clicks: Int)
    case mouseUp(MouseButton)
    /// Momentum is the coasting after the fingers left the trackpad.
    case scrolled(dx: Double, dy: Double, isMomentum: Bool)
    case keyDown(keyCode: UInt16, isRepeat: Bool)
    case keyUp(keyCode: UInt16)
    case modifiersChanged(isPress: Bool)
  }

  var kind: Kind
  var modifiers: KeyModifiers = []
  /// Posted by Wingsuit itself.
  var isOurs = false
  /// The user's, but meant for the app: a click on the bar, typing in its field, its shortcut.
  var isForUs = false
  var at: MonotonicTime
}

/// Decides when the user takes over and when Esc means stop. Pure, so every case is testable without
/// a permission.
struct TakeoverLogic: Sendable {
  struct Verdict: OptionSet, Sendable {
    var rawValue: Int
    static let takeover = Verdict(rawValue: 1)
    static let escapeTwice = Verdict(rawValue: 2)
    /// The user did something on purpose, whether or not it's a new takeover.
    static let activity = Verdict(rawValue: 4)
  }

  /// After this long without input, the next input counts as a new takeover.
  static let quietSpell = Duration.milliseconds(250)
  /// A bumped desk moves the pointer less than this.
  static let bumpDistance = 3.0
  /// Small movements add up unless the pointer rests this long, so a slow, deliberate movement counts.
  static let bumpMemory = Duration.milliseconds(400)
  static let escapeWindow = Duration.seconds(1)
  static let escapeKey: UInt16 = 53

  /// While true, Esc belongs to Wingsuit's text field.
  var textFieldHasDraft = false {
    didSet { if textFieldHasDraft { firstEscapeAt = nil } }
  }
  /// The last press, key, drag or turn of the wheel. Moving the pointer doesn't count: people do that all the time, and
  /// it kept tasks waiting for as long as somebody looked around.
  private(set) var lastInputAt: MonotonicTime?
  /// A button is down.
  private(set) var isHolding = false
  /// The last click or key. The pointer doesn't count.
  private var lastTouchAt: MonotonicTime?
  private var isArmed = true
  private var travelled = 0.0
  private var lastMoveAt: MonotonicTime?
  private var firstEscapeAt: MonotonicTime?

  mutating func handle(_ event: ObservedEvent) -> Verdict {
    if event.isOurs {
      // Wingsuit is acting again, so the very next touch is a takeover, even right after the last one.
      isArmed = true
      return []
    }
    var verdict: Verdict = []
    if isDoubleEscape(event) { verdict.insert(.escapeTwice) }

    let isActivity: Bool
    let startsTakeover: Bool
    switch event.kind {
    case .moved(let distance):
      // The pointer passes over the screen all the time. That stopped tasks nobody wanted to stop.
      if travelsFarEnough(distance, at: event.at) { verdict.insert(.activity) }
      return verdict
    case .dragged, .mouseDown:
      isHolding = true
      (isActivity, startsTakeover) = (true, true)
    case .scrolled(let dx, let dy, let isMomentum):
      isActivity = !isMomentum && (dx != 0 || dy != 0)
      startsTakeover = false
    case .keyDown(_, let isRepeat):
      (isActivity, startsTakeover) = (true, !isRepeat)
    case .modifiersChanged:
      // Half of a shortcut, perhaps the app's own.
      (isActivity, startsTakeover) = (true, false)
    case .mouseUp, .keyUp:
      if case .mouseUp = event.kind { isHolding = false }
      // Letting go ends something that already counted.
      (isActivity, startsTakeover) = (true, false)
    }
    guard isActivity else { return verdict }

    // A click on the app's own window, such as Approve, isn't a hand it has to wait for.
    if !event.isForUs { lastInputAt = max(event.at, lastInputAt ?? event.at) }
    verdict.insert(.activity)
    if startsTakeover, !event.isForUs {
      let wasQuiet = lastTouchAt.map { event.at - $0 >= Self.quietSpell } ?? true
      lastTouchAt = event.at
      if isArmed || wasQuiet {
        isArmed = false
        verdict.insert(.takeover)
      }
    }
    return verdict
  }

  private mutating func travelsFarEnough(_ distance: Double, at time: MonotonicTime) -> Bool {
    if let lastMoveAt, time - lastMoveAt > Self.bumpMemory { travelled = 0 }
    lastMoveAt = time
    travelled += distance
    return travelled >= Self.bumpDistance
  }

  private mutating func isDoubleEscape(_ event: ObservedEvent) -> Bool {
    guard case .keyDown(let keyCode, let isRepeat) = event.kind, !isRepeat else { return false }
    guard keyCode == Self.escapeKey, event.modifiers.isEmpty, !textFieldHasDraft else {
      firstEscapeAt = nil
      return false
    }
    if let first = firstEscapeAt, event.at - first <= Self.escapeWindow {
      firstEscapeAt = nil
      return true
    }
    firstEscapeAt = event.at
    return false
  }
}
