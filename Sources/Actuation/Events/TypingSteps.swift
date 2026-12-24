import WingsuitCore

/// The steps that type a text, worked out as they're needed so that even a very long text starts at
/// once.
struct TypingSteps: Sequence, IteratorProtocol, Sendable {
  private let text: String
  private let keyboard: Keyboard
  private let pacing: Pacing
  private var variation: Variation
  private let isInBursts: Bool

  private var index: String.Index
  private var pending: [ActionPlan.Step] = []
  /// What's still missing until the next key, counted from the last step.
  private var gap = Duration.zero
  private var isAfterTab = false
  private var holdsShift = false

  /// From this many characters on, text at the fast speed goes out in bursts.
  static let burstThreshold = 200
  /// UTF-16 units per event. More than 20 are known to get lost on the way to an app.
  static let longestString = 20

  init(_ text: String, on keyboard: Keyboard, pacing: Pacing, variation: Variation) {
    self.text = text
    self.keyboard = keyboard
    self.pacing = pacing
    self.variation = variation
    index = text.startIndex
    let threshold = text.index(
      text.startIndex, offsetBy: Self.burstThreshold, limitedBy: text.endIndex)
    isInBursts =
      pacing.typing <= Pacing.burst && threshold != nil && threshold != text.endIndex
  }

  mutating func next() -> ActionPlan.Step? {
    if pending.isEmpty { refill() }
    return pending.isEmpty ? nil : pending.removeFirst()
  }

  private mutating func refill() {
    guard index < text.endIndex else {
      if holdsShift { setShift(false) }
      return
    }
    let character = text[index]
    switch character {
    case "\n", "\r\n", "\r", "\u{85}":
      index = text.index(after: index)
      press(KeyPress(0x24), needsShift: false)
    case "\t":
      index = text.index(after: index)
      press(KeyPress(0x30), needsShift: false)
      isAfterTab = true
    default:
      if isInBursts {
        burst()
      } else if character.utf16.count > Self.longestString {
        index = text.index(after: index)
        for piece in pieces(of: character) { type(piece) }
      } else {
        index = text.index(after: index)
        let typing = keyboard.typing(character)
        press(typing.key, needsShift: typing.needsShift)
      }
    }
  }

  private mutating func press(_ key: KeyPress, needsShift: Bool) {
    if holdsShift != needsShift { setShift(needsShift) }
    let interval = pacing.typing * variation.next()
    let press = Swift.min(interval * 0.45, .milliseconds(40))
    addDown(key)
    pending.append(.beat(press, .keyUp(key)))
    gap = interval - press
  }

  private mutating func addDown(_ key: KeyPress) {
    let event = InputEvent.keyDown(key, isRepeat: false)
    pending.append(isAfterTab ? .rest(Pacing.focusChange, event) : .beat(gap, event))
    isAfterTab = false
    gap = .zero
  }

  /// ⇧ stays down across capitals that follow each other, as when a person types.
  private mutating func setShift(_ isHeld: Bool) {
    pending.append(.beat(gap, isHeld ? .modifierDown(.leftShift) : .modifierUp(.leftShift)))
    gap = .zero
    holdsShift = isHeld
  }

  /// As many characters as fit into one event, up to the next line break or tab.
  private mutating func burst() {
    var piece = ""
    var length = 0
    while index < text.endIndex {
      let character = text[index]
      let size = character.utf16.count
      if character.isNewline && character != "\u{2028}" && character != "\u{2029}"
        || character == "\t"
      {
        break
      }
      if size > Self.longestString {
        if !piece.isEmpty { break }
        index = text.index(after: index)
        for part in pieces(of: character) { type(part) }
        return
      }
      guard length + size <= Self.longestString else { break }
      piece.append(character)
      length += size
      index = text.index(after: index)
    }
    type(piece)
  }

  private mutating func type(_ piece: String) {
    let key = KeyPress(KeyPress.neutralCode, text: piece)
    let interval = (isInBursts ? Pacing.burst : pacing.typing) * variation.next()
    addDown(key)
    pending.append(.beat(interval * 0.45, .keyUp(key)))
    gap = interval * 0.55
  }

  /// Splits a character that's too long for one event, such as a letter under a pile of accents,
  /// without cutting a code point in half. The app puts it together again.
  private func pieces(of character: Character) -> [String] {
    var pieces: [String] = [""]
    var length = 0
    for scalar in character.unicodeScalars {
      let size = scalar.utf16.count
      if length + size > Self.longestString {
        pieces.append("")
        length = 0
      }
      pieces[pieces.count - 1].unicodeScalars.append(scalar)
      length += size
    }
    return pieces
  }
}
