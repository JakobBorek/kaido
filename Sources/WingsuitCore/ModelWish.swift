import Foundation

/// "Switch to a better model", "use Opus for this", "back to the normal model": alone, or beside a task in the same
/// sentence.
public struct ModelWish: Sendable, Hashable {
  public enum Kind: Sendable, Hashable {
    case better, best, faster, usual
    /// `opus`, and a version if one was said.
    case named(String, version: String?)
  }

  public var kind: Kind
  /// What's left of the sentence. Empty when it was only about the model.
  public var rest: String

  public init?(_ text: String) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let kind: Kind
    let range: Range<String.Index>
    if let match = text.firstMatch(of: Self.described),
      let found = Self.words.first(where: { $0.value.contains(match.output.word.lowercased()) })?
        .key
    {
      (kind, range) = (found, match.range)
    } else if let match = text.firstMatch(of: Self.named) {
      let version = match.output.version.map { String($0).replacing(",", with: ".") }
      (kind, range) = (.named(match.output.name.lowercased(), version: version), match.range)
    } else {
      return nil
    }
    self.kind = kind
    let parts = [text[..<range.lowerBound], text[range.upperBound...]].map {
      $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,;.!?\n"))
        .replacing(/^(?:and|then|und|dann|to|um)\s+/.ignoresCase(), with: "")
        .replacing(/\s+(?:and|then|but|und|dann)$/.ignoresCase(), with: "")
    }
    rest = parts.filter { !$0.isEmpty && !Self.isFiller($0) }.joined(separator: ". ")
  }

  /// It may be the start of one, so nothing is begun before the sentence is over.
  public static func mayBegin(_ text: String) -> Bool { text.prefixMatch(of: opening) != nil }

  private static func isFiller(_ text: String) -> Bool {
    let words = text.lowercased().split { !$0.isLetter }.map(String.init)
    return words.allSatisfy {
      [
        "please", "hey", "ok", "okay", "can", "you", "could", "now", "bitte", "jetzt", "thanks",
        "yes", "no",
        "so", "hello", "for", "this", "that", "it", "kaido", "danke",
      ].contains($0)
    }
  }

  private static let words: [Kind: Set<String>] = [
    .better: [
      "better", "higher", "stronger", "smarter", "bigger", "larger", "more powerful",
      "more capable",
      "more intelligent", "more advanced", "besseres", "besseren", "stärkeren", "höheren",
      "stärkeres", "höheres", "größeres",
      "schlaueres",
    ],
    .best: [
      "best", "strongest", "smartest", "highest", "biggest", "most powerful", "most capable",
      "most intelligent", "beste", "besten", "stärkste", "stärksten",
    ],
    .faster: [
      "faster", "fastest", "quicker", "cheaper", "cheapest", "smaller", "lighter", "lower",
      "simpler",
      "schnelleres", "schnelleren", "günstigeren", "schnellste", "günstigeres", "kleineres",
    ],
    .usual: [
      "normal", "usual", "standard", "default", "regular", "automatic", "previous", "old",
      "normale",
      "normalen", "übliche", "üblichen", "alte", "alten",
    ],
  ]

  // Regular expressions aren't Sendable, though these never change.
  nonisolated(unsafe) private static let described =
    #/
    (?:\b(?:please|can\ you|could\ you|just|also|bitte)\s+)*
    \b(?:switch|change|go|move|use|using|take|try|set|with|on|wechsle|wechsel|nimm|benutze|nutze|mit)
    (?:\s+(?:back|over|up|down|it|yourself|me|the\ model|your\ model|zurück))*
    (?:\s+(?:to|into|with|zu|zum|auf|on))?
    (?:\s+(?:a|an|the|your|one|ein|einem|das|dem|the\ next))?
    \s+(?<word>more\ (?:powerful|capable|intelligent|advanced)|most\ (?:powerful|capable|intelligent)|[a-zäöüß]+)
    \s+(?:claude\s+|ai\s+|ki[\ \-]?)?(?:model|modell|ai|ki)\b(?!\s+(?:of|from|von|train|car|plane))
    (?:\s+(?:for|für)\s+(?:this|that|it|this\ one|this\ task|that\ task|the\ task|dies|das|diese\ aufgabe)\b)?
    (?:\s+(?:please|now|instead|bitte|jetzt)\b)*
    /#.ignoresCase()

  nonisolated(unsafe) private static let named =
    #/
    (?:\b(?:please|can\ you|could\ you|just|also|bitte)\s+)*
    \b(?:(?:switch|change|go|move|wechsle|wechsel)
        (?:\s+(?:back|over|up|down|it|yourself|the\ model|your\ model|zurück))*\s+(?:to|zu|auf)
      |(?:use|using|take|try|with|nimm|benutze|nutze|mit))
    \s+(?:claude\s+)?(?<name>opus|sonnet|haiku|fable)\b
    (?:\s+(?<version>\d(?:[.,]\d)?)\b)?
    (?:\s+(?:model|modell)\b)?
    (?:\s+(?:for|für)\s+(?:this|that|it|this\ one|this\ task|that\ task|the\ task|dies|das)\b)?
    (?:\s+(?:please|now|instead|bitte|jetzt)\b)*
    (?=\s*(?:$|[,.;!?])|\s+(?:and|then|to|und|dann)\b)
    /#.ignoresCase()

  nonisolated(unsafe) private static let opening =
    #/
    (?:(?:please|can\ you|could\ you|hey|ok|okay|now|bitte|kaido)[,.!]?\s+)*
    (?:switch|change|go\ back|wechsle|wechsel)\s+(?:back\s+)?(?:to|the\ model|your\ model|zu|auf)\b
    /#.ignoresCase()
}

extension WingsuitSettings {
  /// From the quickest to the strongest.
  static let ladder = [
    "claude-haiku-5-5", "claude-sonnet-5-6", "claude-opus-5-6", "claude-fable-5-2",
  ]
  private static let versions: Set<String> = [
    "claude-haiku-5-5", "claude-sonnet-5", "claude-sonnet-5-5", "claude-sonnet-5-6",
    "claude-opus-5",
    "claude-opus-5-5", "claude-opus-5-6", "claude-fable-5", "claude-fable-5-1", "claude-fable-5-2",
  ]

  /// Changes the model the way the user said it, and says what's used from now on.
  public mutating func applyModel(_ wish: ModelWish.Kind) -> String {
    if engine == .custom, let models = customEndpoint?.planModels, !models.isEmpty {
      return applyPlanModel(wish, models)
    }
    guard engine == .claude else {
      let model = engine == .custom ? customEndpoint?.model : localModel
      return
        "Your own provider is in charge\(model.map { " with \($0)" } ?? ""). Choose its model in Settings, AI Models."
    }
    // Without a choice it's Sonnet for the easy things and Opus for the rest. Better than that is Opus for all.
    let step = claudeModel.map { model in
      Self.ladder.firstIndex(of: model) ?? Self.ladder.firstIndex {
        $0.contains(Self.family(of: model))
      } ?? 2
    }
    switch wish {
    case .usual: claudeModel = nil
    case .best: claudeModel = Self.ladder.last
    case .better: claudeModel = Self.ladder[min((step ?? 1) + 1, Self.ladder.count - 1)]
    case .faster: claudeModel = Self.ladder[max((step ?? 2) - 1, 0)]
    case .named(let family, let version):
      let exact = version.map { "claude-\(family)-\($0.replacing(".", with: "-"))" }
      claudeModel =
        exact.flatMap { Self.versions.contains($0) ? $0 : nil }
        ?? Self.ladder.first { $0.contains(family) } ?? claudeModel
    }
    guard let claudeModel else {
      return "Back to normal: Sonnet for quick things, Opus for the rest."
    }
    let name = Self.name(of: claudeModel)
    switch wish {
    case .better where step == Self.ladder.count - 1: return "\(name) is already the strongest one."
    case .faster where step == 0: return "\(name) is already the fastest one."
    default: return "Now using \(name). Say “normal model” to go back."
    }
  }

  private mutating func applyPlanModel(_ wish: ModelWish.Kind, _ models: [String]) -> String {
    let step = chosenModel.flatMap(models.firstIndex(of:))
    let last = models.count - 1
    switch wish {
    case .usual:
      chosenModel = nil
      guard let pair = automaticModels else { return "Back to normal." }
      return "Back to normal: \(pair.quick) for quick things, \(pair.smart) for the rest."
    case .named:
      return "You're on your \(ChatGPTPlan.name) plan. Choose one of its models in the menu."
    case .best: chosenModel = models[last]
    case .better: chosenModel = models[min((step ?? 0) + 1, last)]
    case .faster: chosenModel = models[max((step ?? 1) - 1, 0)]
    }
    let name = Self.name(of: chosenModel ?? "")
    switch wish {
    case .better where step == last: return "\(name) is already the strongest one."
    case .faster where step == 0: return "\(name) is already the fastest one."
    default: return "Now using \(name). Say “normal model” to go back."
    }
  }

  /// `claude-opus-5-6` as "Opus 5.6", `gpt-6.1-terra` as "GPT-6.1 Terra".
  public static func name(of model: String) -> String {
    if model.hasPrefix("gpt-") {
      let parts = model.dropFirst(4).split(separator: "-")
      return "GPT-"
        + parts.map { $0.first?.isLetter == true ? $0.capitalized : String($0) }
        .joined(separator: " ")
    }
    let parts = model.split(separator: "-").dropFirst()
    guard let family = parts.first else { return model }
    let version = parts.dropFirst().prefix { $0.count <= 2 }.joined(separator: ".")
    return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
  }

  private static func family(of model: String) -> String {
    model.split(separator: "-").dropFirst().first.map(String.init) ?? model
  }
}
