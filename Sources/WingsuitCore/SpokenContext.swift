import Foundation

/// What the words being spoken are probably about. Speech recognition only hears sounds. This is what
/// anybody looking at the same screen would know on top: a card waits for an answer, these buttons can be
/// pressed, and these names are there to read.
public struct SpokenContext: Sendable, Equatable {
  /// An approval card is open, so a word on its own is most likely the answer to it.
  public var isDeciding: Bool
  /// A question is open, so a single word can be the answer.
  public var isAnswering = false
  /// A text is being dictated. A pause is for thinking, and buttons are only words.
  public var isDictating = false
  /// The user explains something longer, such as a skill, and may take their time.
  public var isExplaining = false
  /// What can be pressed, as it's written on the screen.
  public var buttons: [String]
  /// Words on the screen that are in no dictionary: people, products, files.
  public var names: [String]

  public init(isDeciding: Bool = false, buttons: [String] = [], names: [String] = []) {
    self.isDeciding = isDeciding
    self.buttons = buttons
    self.names = names
  }

  /// What was most likely said. `isCommon` tells real words, which are never taken for a misheard name.
  public func read(_ text: String, isCommon: (String) -> Bool = { _ in false }) -> String {
    if isDeciding, let answer = Self.answer(in: text) { return answer }
    var text = text
    if !names.isEmpty {
      text = Vocabulary(names.map { VocabularyWord(text: $0) }).corrected(text, sparing: isCommon)
    }
    return pressing(text)
  }

  // MARK: The answer to a card

  /// "It prove", "a prove" and "improve" are what the recognizer makes of "approve". Only when that's all that
  /// was said, so a sentence that merely contains such a word decides nothing.
  public static func answer(in text: String) -> String? {
    var words = Vocabulary.split(text).map(Vocabulary.plain).filter { !$0.isEmpty }
    guard (1...4).contains(words.count) else { return nil }
    while words.count > 1, let first = words.first, openings.contains(first) { words.removeFirst() }
    while words.count > 1, let last = words.last, endings.contains(last) { words.removeLast() }
    guard words.count <= 2 else { return nil }
    let end = text.last.map { ".!".contains($0) } == true ? "." : ""
    let letters = words.joined()
    if isApproval(letters) { return "Approve" + end }
    // "Council", "can sell", "console".
    if Vocabulary.sound(of: letters) == "knsl" { return "Cancel" + end }
    return nil
  }

  private static func isApproval(_ letters: String) -> Bool {
    var sound = Substring(Vocabulary.sound(of: letters))
    // The quiet first syllable is what gets lost or turned into "it", "in" or "im".
    if sound.first == "a" { sound = sound.dropFirst() }
    if let next = sound.first, "tn".contains(next) { sound = sound.dropFirst() }
    guard ["prf", "prft", "prfs"].contains(sound) else { return false }
    return Vocabulary.distance(Vocabulary.spoken(letters), Vocabulary.spoken("approve")) <= 2
  }

  private static let openings = AppIdentity.spokenNames.union([
    "hey", "ok", "okay", "yes", "yeah", "ja", "please", "bitte", "uh", "um", "ah", "oh", "a", "i",
    "the",
    "to", "and", "it", "in", "app",
  ])
  private static let endings: Set<String> = ["it", "that", "this", "please", "bitte", "now", "es"]

  // MARK: Buttons

  /// "Click sent" while there's a Send button and nothing called "sent".
  private func pressing(_ text: String) -> String {
    guard !buttons.isEmpty, let start = text.prefixMatch(of: Self.verbs)?.range.upperBound else {
      return text
    }
    let words = Vocabulary.split(String(text[start...]))
    let labels = Dictionary(
      buttons.map { (Vocabulary.split($0).map(Vocabulary.plain).joined(), $0) },
      uniquingKeysWith: { first, _ in first })
    let counts = (1...3).filter { $0 <= words.count }.reversed()
    func heard(_ count: Int) -> String { words.prefix(count).map(Vocabulary.plain).joined() }
    guard !counts.contains(where: { labels[heard($0)] != nil }) else { return text }
    for count in counts {
      let letters = heard(count)
      let near = labels.filter { Self.isNearly(letters, $0.key) }
      guard near.count == 1, let label = near.first?.value else { continue }
      let last = words[count - 1]
      let end = String(last.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed())
      let rest = words.dropFirst(count).map { " " + $0 }.joined()
      return text[..<start] + label + end + rest
    }
    return text
  }

  /// Sounds the same and is written almost the same. Whatever is less clear is for the model, which sees the
  /// screen as well.
  private static func isNearly(_ heard: String, _ label: String) -> Bool {
    guard min(heard.count, label.count) >= 4, heard != label,
      Vocabulary.sound(of: heard) == Vocabulary.sound(of: label)
    else { return false }
    return Vocabulary.distance(Vocabulary.spoken(heard), Vocabulary.spoken(label))
      <= (label.count >= 8 ? 2 : 1)
  }

  // Regexes aren't Sendable, though this one never changes.
  nonisolated(unsafe) private static let verbs =
    /\s*(?:(?:hey|ok|okay|please|now|and|then|bitte|jetzt)[,.]?\s+)*(?:click|press|tap|hit|push|select|choose|klick(?:e)?|drück(?:e)?|tipp(?:e)?|wähle?)\s+(?:(?:on|auf)\s+)?(?:(?:the|a|den|die|das)\s+)?/
    .ignoresCase()
}
