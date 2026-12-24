import WingsuitCore

/// What an action does, one small step at a time.
struct ActionPlan {
  struct Step: Sendable, Equatable {
    var timing: Timing
    var act: Act
  }

  enum Timing: Sendable, Equatable {
    /// At least this long after the previous event really went out. For rests an app depends on.
    case rest(Duration)
    /// Counted from when the previous event was due, so a late one is made up for. For rhythm.
    case beat(Duration)
  }

  enum Act: Sendable, Equatable {
    case post(InputEvent)
    /// Puts the pointer on the target and remembers where the user had it.
    case borrowPointer(to: ScreenPoint)
    /// The pointer stays wherever the agent puts it from now on.
    case keepPointer
  }

  var steps: AnySequence<Step> = AnySequence([])
  /// Refused while secure input is on.
  var entersText = false
  /// Whether the user gets the pointer back afterwards.
  var returnsPointer = false

  static var nothing: ActionPlan { ActionPlan() }
}

/// Works out the steps of an action. Posts nothing and never waits.
struct ActionPlanner: Sendable {
  var pacing: Pacing
  var keyRepeat: KeyRepeat
  var variation: Variation
  /// Needed for keys and text only.
  var keyboard: Keyboard?
  /// Where the agent's cursor is, or the pointer while the agent hasn't used one.
  var cursor: ScreenPoint?
  var pointer: ScreenPoint?
  var held: HeldInputs

  typealias Step = ActionPlan.Step

  /// One wheel click scrolls three lines of text, as on the desktops the toolset was made on.
  static let pointsPerWheelClick = 60

  func plan(_ action: InputAction) throws(ActuationError) -> ActionPlan {
    switch action {
    case .click(let button, let count, let point, let modifiers):
      return try click(button, count: count, at: try target(point), modifiers)
    case .drag(let start, let end, let modifiers): return drag(from: start, to: end, modifiers)
    case .move(let point): return move(to: point)
    case .mouseDown: return try mouseDown()
    case .mouseUp: return mouseUp()
    case .scroll(let direction, let amount, let point, let modifiers):
      return try scroll(direction, amount: amount, at: try target(point), modifiers)
    case .type(let text): return try type(text)
    case .key(let chord, let count): return try press(chord, count: count)
    case .holdKey(let chord, let duration): return try hold(chord, for: duration)
    }
  }

  // MARK: Mouse

  private func target(_ point: ScreenPoint?) throws(ActuationError) -> ScreenPoint {
    guard let point = point ?? cursor ?? pointer else {
      throw .failed("there's no pointer position yet; give a coordinate")
    }
    guard point.x.isFinite, point.y.isFinite else { throw .failed("the position isn't a number") }
    return point
  }

  private func click(
    _ button: MouseButton, count: Int, at point: ScreenPoint, _ modifiers: KeyModifiers
  ) throws(ActuationError) -> ActionPlan {
    guard (1...3).contains(count) else { throw .failed("a click count must be from 1 to 3") }
    var steps = endDrag()
    steps.append(Step(timing: .rest(.zero), act: .borrowPointer(to: point)))
    steps += hold(modifiers.keys, after: pacing.settle)
    for click in 1...count {
      let rest =
        click > 1 ? pacing.betweenClicks : modifiers.isEmpty ? pacing.settle : pacing.modifierLead
      steps.append(.rest(rest, .buttonDown(button, at: point, clicks: click)))
      steps.append(.rest(pacing.press, .buttonUp(button, at: point, clicks: click)))
    }
    steps += release(modifiers.keys)
    return ActionPlan(steps: AnySequence(steps), returnsPointer: true)
  }

  private func drag(
    from start: ScreenPoint, to end: ScreenPoint, _ modifiers: KeyModifiers
  ) -> ActionPlan {
    var steps = endDrag()
    steps.append(Step(timing: .rest(.zero), act: .borrowPointer(to: start)))
    steps += hold(modifiers.keys, after: pacing.settle)
    steps.append(
      .rest(
        modifiers.isEmpty ? pacing.settle : pacing.modifierLead,
        .buttonDown(.left, at: start, clicks: 1)))
    let path = path(from: start, to: end)
    for (index, point) in path.enumerated() {
      steps.append(
        index == 0 ? .rest(pacing.grab, .pointer(to: point)) : .frame(.pointer(to: point)))
    }
    if path.isEmpty {
      steps.append(.rest(pacing.press, .buttonUp(.left, at: end, clicks: 1)))
    } else {
      // Drop targets decide on the drag's updates, so one more arrives while it rests there.
      steps.append(.rest(pacing.drop / 2, .pointer(to: end)))
      steps.append(.rest(pacing.drop / 2, .buttonUp(.left, at: end, clicks: 1)))
    }
    steps += release(modifiers.keys)
    return ActionPlan(steps: AnySequence(steps), returnsPointer: true)
  }

  private func move(to end: ScreenPoint) -> ActionPlan {
    var steps = [Step(timing: .rest(.zero), act: .keepPointer)]
    if !held.buttons.isEmpty, let pointer {
      let path = path(from: pointer, to: end)
      steps += path.enumerated().map { index, point in
        index == 0 ? .rest(.zero, .pointer(to: point)) : .frame(.pointer(to: point))
      }
    } else {
      // Two events: the first one enters whatever is there, the second moves on it. Some hover
      // menus need both. It comes from close by, so it crosses nothing else on the way.
      if let pointer, pointer.distance(to: end) >= 1 {
        let share = min(2 / pointer.distance(to: end), 0.5)
        steps.append(.rest(.zero, .pointer(to: end.moved(towards: pointer, by: share))))
        steps.append(.frame(.pointer(to: end)))
      } else {
        steps.append(.rest(.zero, .pointer(to: end)))
      }
    }
    return ActionPlan(steps: AnySequence(steps))
  }

  private func mouseDown() throws(ActuationError) -> ActionPlan {
    guard held.buttons.isEmpty else { return .nothing }
    let point = try target(nil)
    return ActionPlan(
      steps: AnySequence([
        Step(timing: .rest(.zero), act: .borrowPointer(to: point)),
        .rest(pacing.settle, .buttonDown(.left, at: point, clicks: 1)),
      ]))
  }

  private func mouseUp() -> ActionPlan {
    let steps = endDrag()
    return steps.isEmpty ? .nothing : ActionPlan(steps: AnySequence(steps), returnsPointer: true)
  }

  /// Lets go of a button that `mouseDown` left pressed.
  private func endDrag() -> [Step] {
    held.buttons.map { held in
      let point = pointer ?? held.pressedAt
      return .rest(.zero, .buttonUp(held.button, at: point, clicks: held.clicks))
    }
  }

  private func scroll(
    _ direction: ScrollDirection, amount: Int, at point: ScreenPoint, _ modifiers: KeyModifiers
  ) throws(ActuationError) -> ActionPlan {
    guard (0...1000).contains(amount) else {
      throw .failed("a scroll amount must be from 0 to 1000")
    }
    guard amount > 0 else { return .nothing }
    let total = amount * Self.pointsPerWheelClick
    var steps: [Step]
    if held.buttons.isEmpty {
      steps = [Step(timing: .rest(.zero), act: .borrowPointer(to: point))]
    } else {
      // In the middle of a drag, the pointer has to stay with it.
      steps = [.rest(.zero, .pointer(to: point))]
    }
    steps += hold(modifiers.keys, after: pacing.settle)
    let time = Pacing.duration(of: Double(total), in: pacing.scroll)
    let frames = max(4, Int((time / Pacing.frame).rounded()))
    var done = 0
    var isFirst = true
    for frame in 1...frames {
      // Rounding the running total instead of each piece makes the sum exact.
      let reached = Int((Double(total) * Pacing.ease(Double(frame) / Double(frames))).rounded())
      guard reached > done else { continue }
      let delta = reached - done
      done = reached
      let event: InputEvent =
        switch direction {
        case .up: .scroll(dx: 0, dy: delta, at: point)
        case .down: .scroll(dx: 0, dy: -delta, at: point)
        case .left: .scroll(dx: delta, dy: 0, at: point)
        case .right: .scroll(dx: -delta, dy: 0, at: point)
        }
      let lead = modifiers.isEmpty ? pacing.settle : pacing.modifierLead
      steps.append(isFirst ? .rest(lead, event) : .frame(event))
      isFirst = false
    }
    steps += release(modifiers.keys)
    return ActionPlan(steps: AnySequence(steps), returnsPointer: held.buttons.isEmpty)
  }

  /// The points of a movement, a frame apart, without the start. A straight line: in a drawing app
  /// the path is the drawing. Only its speed is like a hand's.
  private func path(from start: ScreenPoint, to end: ScreenPoint) -> [ScreenPoint] {
    let distance = start.distance(to: end)
    guard distance > 0 else { return [] }
    let time = Pacing.duration(of: distance, in: pacing.drag)
    let frames = max(1, min(Int((time / Pacing.frame).rounded()), Int((distance * 2).rounded(.up))))
    return (1...frames).map { frame in
      frame == frames
        ? end : start.moved(towards: end, by: Pacing.ease(Double(frame) / Double(frames)))
    }
  }

  // MARK: Keyboard

  private func hold(_ keys: [ModifierKey], after rest: Duration) -> [Step] {
    keys.enumerated().map { index, key in .rest(index == 0 ? rest : .zero, .modifierDown(key)) }
  }

  private func release(_ keys: [ModifierKey]) -> [Step] {
    keys.reversed().enumerated().map { index, key in
      .rest(index == 0 ? pacing.modifierLead : .zero, .modifierUp(key))
    }
  }

  private func type(_ text: String) throws(ActuationError) -> ActionPlan {
    if let scalar = text.unicodeScalars.first(where: \.isCommand) {
      let code = String(scalar.value, radix: 16, uppercase: true)
      throw .failed("the text has a control character in it (U+\(code)); press keys with `key`")
    }
    guard !text.isEmpty else { return .nothing }
    guard let keyboard else { throw .failed("the keyboard layout isn't known") }
    let steps = TypingSteps(text, on: keyboard, pacing: pacing, variation: variation)
    return ActionPlan(steps: AnySequence(steps), entersText: true)
  }

  private func press(_ chord: String, count: Int) throws(ActuationError) -> ActionPlan {
    guard (1...1000).contains(count) else { throw .failed("a repeat must be from 1 to 1000") }
    let chord = try resolve(chord)
    var steps: [Step] = []
    for index in 0..<count {
      steps += down(chord, after: index == 0 ? .zero : pacing.betweenChords)
      steps += up(chord, after: pacing.press)
    }
    return ActionPlan(steps: AnySequence(steps), entersText: chord.entersText)
  }

  private func hold(_ chord: String, for duration: Duration) throws(ActuationError) -> ActionPlan {
    let chord = try resolve(chord)
    let duration = min(max(duration, .zero), ToolCodec.maximumDuration)
    var steps = down(chord, after: .zero)
    var left = duration
    // As on real hardware, only the last key pressed repeats, and modifiers never do.
    if let key = chord.keys.last {
      var gap = keyRepeat.delay
      while left > gap {
        steps.append(Step(timing: .beat(gap), act: .post(key.down(isRepeat: true))))
        left -= gap
        gap = keyRepeat.interval
      }
    }
    steps += up(chord, after: left)
    if let first = steps.firstIndex(where: { $0.act == .post(chord.firstUp) }) {
      // The hold lasts as long as asked for, however late the repeats before it went out.
      steps[first].timing = .beat(left)
    }
    return ActionPlan(steps: AnySequence(steps), entersText: chord.entersText)
  }

  private struct Chord {
    var modifiers: [ModifierKey]
    var keys: [ChordKey]
    var entersText: Bool

    /// The event that starts letting go.
    var firstUp: InputEvent {
      keys.last?.up ?? modifiers.last.map { .modifierUp($0) } ?? .modifierUp(.function)
    }
  }

  private enum ChordKey {
    case key(KeyPress)
    case media(MediaKey)

    func down(isRepeat: Bool) -> InputEvent {
      switch self {
      case .key(let key): .keyDown(key, isRepeat: isRepeat)
      case .media(let key): .mediaDown(key, isRepeat: isRepeat)
      }
    }

    var up: InputEvent {
      switch self {
      case .key(let key): .keyUp(key)
      case .media(let key): .mediaUp(key)
      }
    }
  }

  private func down(_ chord: Chord, after rest: Duration) -> [Step] {
    var steps = hold(chord.modifiers, after: rest)
    for (index, key) in chord.keys.enumerated() {
      let lead = index > 0 ? .zero : chord.modifiers.isEmpty ? rest : pacing.modifierLead
      steps.append(.rest(lead, key.down(isRepeat: false)))
    }
    return steps
  }

  private func up(_ chord: Chord, after rest: Duration) -> [Step] {
    var steps = chord.keys.reversed().enumerated().map { index, key in
      Step.rest(index == 0 ? rest : .zero, key.up)
    }
    var ups = release(chord.modifiers)
    if chord.keys.isEmpty, !ups.isEmpty { ups[0].timing = .rest(rest) }
    steps += ups
    return steps
  }

  /// Finds the keys for a combination on the user's keyboard.
  private func resolve(_ text: String) throws(ActuationError) -> Chord {
    let chord = try KeyChord(text)
    guard let keyboard else { throw .failed("the keyboard layout isn't known") }
    var modifiers = chord.modifiers
    var keys: [ChordKey] = []
    func add(_ needed: KeyModifiers) {
      for key in needed.keys where !modifiers.contains(where: { $0.modifier == key.modifier }) {
        modifiers.append(key)
      }
    }
    let isShortcut = !chord.held.isDisjoint(with: [.shortcut, .option])
    for key in chord.keys {
      switch key {
      case .key(let code), .combination(_, let code): keys.append(.key(KeyPress(code)))
      case .media(let key): keys.append(.media(key))
      case .keypad(let code, let character):
        // The active layout may have other digits on the keypad.
        keys.append(.key(KeyPress(code, text: isShortcut ? nil : String(character))))
      case .character(let character) where isShortcut:
        guard let stroke = keyboard.stroke(forShortcut: character, holding: chord.held) else {
          throw .unknownKey(String(character))
        }
        add(stroke.needs)
        keys.append(.key(KeyPress(stroke.code)))
      case .character(let character):
        let press = keyboard.press(character, holdingShift: chord.held.contains(.shift))
        add(press.needs)
        keys.append(.key(press.key))
      case .modifiers: break
      }
    }
    return Chord(modifiers: modifiers, keys: keys, entersText: chord.entersText)
  }
}

extension ActionPlan.Step {
  static func rest(_ duration: Duration, _ event: InputEvent) -> Self {
    Self(timing: .rest(duration), act: .post(event))
  }

  static func beat(_ duration: Duration, _ event: InputEvent) -> Self {
    Self(timing: .beat(duration), act: .post(event))
  }

  static func frame(_ event: InputEvent) -> Self { .beat(Pacing.frame, event) }
}

extension ScreenPoint {
  /// The point `share` of the way to another, from 0 to 1.
  func moved(towards other: ScreenPoint, by share: Double) -> ScreenPoint {
    ScreenPoint(x: x + (other.x - x) * share, y: y + (other.y - y) * share)
  }
}

extension Unicode.Scalar {
  /// Whether apps take it as an order: Escape, Delete, or the code points AppKit uses for arrow and
  /// function keys. Text must not be able to press keys. Line breaks and tabs have keys of their own.
  fileprivate var isCommand: Bool {
    switch value {
    case 0x09, 0x0A, 0x0D, 0x85: false
    case 0xF700...0xF7FF: true
    default: properties.generalCategory == .control
    }
  }
}
